extends Node3D
## A real bullet (all guns except the RPG): flies at BulletFx.BULLET_SPEED and the shot only counts when the bullet itself touches
## something. Every physics frame it sweeps a ray along the distance it flew, so it can never skip through a thin hit zone, then
## calls `on_hit(hit)` (damage / blood / impact: WeaponController._resolve_shot). The glowing line you see IS the bullet.
## Use:  var b = Bullet.new();  b.setup(muzzle, dir, player.get_rid(), range, speed, callable);  root.add_child(b)

const BulletFx = preload("res://weapons/BulletFx.gd")
const CrowdField = preload("res://world/npc/CrowdField.gd")   # far background walkers have no physics body: the bullet asks the crowd (turns the walker into a real citizen)
const SEG := 2.5          # visible length of the bullet's line (m): the tail fades out

const POOL_MAX := 96       # recycled bullets kept for reuse (no new nodes / meshes per shot)
const VISIBLE_MAX := 48    # above this many live bullets the new ones stay invisible (they still fly and hit: gameplay unchanged)

static var _mat: StandardMaterial3D
static var _pool: Array = []
static var _live := 0
static var _n := 0

var _dir := Vector3.FORWARD
var _from := Vector3.ZERO
var _owner_rid := RID()
var _left := 500.0
var _speed := 157.5
var _on_hit := Callable()
var _mesh: MeshInstance3D
var _up := Vector3.UP
var _q: PhysicsRayQueryParameters3D   # reused every frame (it used to be allocated each physics frame)
var _excl: Array[RID] = []
var _active := false
const PEN_MAX := 0.30       # thickest wall (m) a penetrating bullet can go through
const PEN_KEEP := 0.6       # damage kept after each wall
var _pen := 0
var _pen_scale := 1.0
var _thin := 1.0
var _show := true
var _flown := 0.0   # distance travelled so far: the visible line is never longer than this (it used to start 2.4 m BEHIND the muzzle, through the shooter)


## Pooled spawn: use this instead of Bullet.new() + add_child (reuses a finished bullet when one is available).
static func spawn(root: Node, from: Vector3, dir: Vector3, owner_rid: RID, range_m: float, speed: float, on_hit: Callable, thin: float = 1.0, show_every: int = 1, pen: int = 0) -> Node3D:
	var b: Node3D = null
	while not _pool.is_empty():
		var c = _pool.pop_back()
		if is_instance_valid(c) and not c.is_queued_for_deletion() and not c.is_inside_tree():
			b = c
			break
	var reused := b != null
	if not reused:
		b = new()
	b.setup(from, dir, owner_rid, range_m, speed, on_hit)
	_n += 1
	b._thin = thin
	b._pen = pen
	b._pen_scale = 1.0
	b._show = show_every <= 1 or _n % show_every == 0   # fast automatic weapons draw only every 2nd tracer
	root.add_child(b)
	if reused:
		b._reactivate()
	return b


func _reactivate() -> void:
	_up = Vector3.UP if absf(_dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	_mesh.visible = _show and _live <= VISIBLE_MAX
	set_physics_process(true)
	_active = true
	_live += 1
	_place(_from)


func setup(from: Vector3, dir: Vector3, owner_rid: RID, range_m: float, speed: float, on_hit: Callable) -> void:
	_from = from
	_dir = dir.normalized()
	_owner_rid = owner_rid
	_left = range_m
	_speed = speed
	_on_hit = on_hit
	_flown = 0.0
	_excl = []
	if owner_rid.is_valid():
		_excl.append(owner_rid)
	if _q == null:
		_q = PhysicsRayQueryParameters3D.new()
		_q.collision_mask = 3   # 1 = world, 2 = hit zones (players / citizens)
	_q.exclude = _excl


func _ready() -> void:
	add_to_group("round_fx")   # a bullet still in the air when the round changes is removed with the rest
	top_level = true
	_up = Vector3.UP if absf(_dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	if _mat == null:
		_mat = StandardMaterial3D.new()
		_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat.albedo_color = Color(1.0, 1.0, 0.95, 1.0)
		_mat.albedo_texture = BulletFx.tracer_texture()
		_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mesh = MeshInstance3D.new()
	_mesh.mesh = BulletFx.tracer_mesh()
	_mesh.material_override = _mat
	_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh.visible = _show and _live <= VISIBLE_MAX
	add_child(_mesh)
	_active = true
	_live += 1
	_place(_from)


func _exit_tree() -> void:
	if _active:
		_active = false
		_live = maxi(0, _live - 1)


func _finish() -> void:
	set_physics_process(false)
	_on_hit = Callable()
	_release.call_deferred()


func _release() -> void:
	if not is_inside_tree():
		return
	get_parent().remove_child(self)   # _exit_tree lowers the live counter
	if _pool.size() < POOL_MAX:
		_pool.append(self)
	else:
		queue_free()


func _place(head: Vector3) -> void:
	var cam := get_viewport().get_camera_3d()
	var d: float = head.distance_to(cam.global_position) if cam != null else 10.0
	var thick := (0.012 + d * 0.0006) * _thin      # keeps the line visible at long range
	var seg: float = clampf(_flown, 0.05, SEG)
	_mesh.scale = Vector3(thick, thick, seg)
	_mesh.position = Vector3(0.0, 0.0, seg * 0.5)   # the line trails behind the head (-Z is forward)
	global_transform = Transform3D(Basis.looking_at(_dir, _up), head)


func _physics_process(delta: float) -> void:
	var step := _speed * delta
	var from := global_position
	var to := from + _dir * step
	_q.from = from
	_q.to = to
	_q.exclude = _excl
	var space := get_world_3d().direct_space_state
	var hit := space.intersect_ray(_q)
	if not hit.is_empty():
		# a car whose door is shot off: the bullet goes through the open doorway (it hit nothing) and can reach the driver
		# (also a car whose window pane is shattered: the bullet flies through the empty window frame)
		var hc = hit.get("collider")
		var passes := false
		if hc != null and is_instance_valid(hc):
			for mk in ["car_damage", "car_glass"]:
				if hc.has_meta(mk):
					var cdm = hc.get_meta(mk)
					if cdm != null and is_instance_valid(cdm) and bool(cdm.call("bullet_passes", hit["position"], _dir)):
						passes = true
		if passes:
			var skip: Array[RID] = [(hc as CollisionObject3D).get_rid()]
			skip.append_array(_excl)
			_q.exclude = skip
			hit = space.intersect_ray(_q)
			_q.exclude = _excl
	# a far background walker (CrowdField) on the way: he becomes a real citizen and the bullet hits his zone (only what is in front of any wall counts)
	var crowd_hit: Dictionary = CrowdField.bullet_test(self, from, to if hit.is_empty() else (hit["position"] as Vector3))
	if not crowd_hit.is_empty():
		hit = crowd_hit
	if not hit.is_empty():
		if _on_hit.is_valid():
			hit["pen_scale"] = _pen_scale
			_on_hit.call(hit)
		if _pen > 0 and _try_penetrate(hit, space):
			return
		_finish()
		return
	_left -= step
	_flown += step
	if _left <= 0.0:
		_finish()
		return
	_place(to)


## Thin world surfaces (a plank, a sheet of metal): the bullet comes out the other side with less damage.
## A ray from PEN_MAX behind the hit point back towards it finds the exit face only when the wall is thinner than PEN_MAX.
func _try_penetrate(hit: Dictionary, space: PhysicsDirectSpaceState3D) -> bool:
	var col = hit.get("collider")
	if col == null or not is_instance_valid(col) or col.has_method("zone_for_shape") or col.has_method("npc_hit"):
		return false   # people are never "penetrated": the bullet stops in them
	var p: Vector3 = hit["position"]
	var q := PhysicsRayQueryParameters3D.create(p + _dir * PEN_MAX, p)
	q.collision_mask = 1
	q.exclude = _excl
	var back := space.intersect_ray(q)
	if back.is_empty() or back.get("collider") != col:
		return false
	var thick := p.distance_to(back["position"])
	if thick > PEN_MAX:
		return false
	global_position = back["position"] + _dir * 0.03
	_left -= thick
	_pen -= 1
	_pen_scale *= PEN_KEEP
	return true
