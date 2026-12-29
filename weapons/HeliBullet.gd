extends Node3D
## Helicopter cannon round: SLOW (SPEED), glowing red / orange tracer line that stays visible in the dark (additive, over-bright so the
## bloom picks it up, plus a few real lights shared between all bullets). A hit destroys whatever it touches and kills a person on the spot.
## Only the shooter's device (local_authority = true) applies damage; the copy on the other devices (LanNet._heli_gun) flies for show only.
## Use:  HeliBullet.spawn(scene, muzzle, dir, [chassis_rid, pilot_rid], true, my_peer)   (pooled; orange = last arg)

const BulletFx = preload("res://weapons/BulletFx.gd")
const CollisionSparks = preload("res://vehicles/damage/CollisionSparks.gd")

const SPEED := 86.4            # m/s (+20 %; a normal bullet is 210): still slow, you can watch it fly
const RANGE := 420.0           # m
const SEG := 3.4               # visible length of the line (m)
const KILL_DAMAGE := 150.0     # the most LanNet accepts for one hit: kills a player (100 hp) at once
const MASK := 1 | 2 | 128      # world + cars + props (1), hit zones of players / citizens (2), bodies (8)
const MAX_LIGHTS := 4          # real lights alive at the same time (mobile renderer: few lights = no stutter)

const COL_OUTER := Color(1.0, 0.05, 0.0, 0.55)
const COL_MID := Color(1.0, 0.30, 0.02, 0.95)
const COL_CORE := Color(1.0, 0.72, 0.28, 1.0)

static var _lights_alive: int = 0
static var _pool: Array = []   # recycled bullets (no node creation / free per round)
const POOL_MAX := 32
static var _shader: Shader
static var _mats: Array[ShaderMaterial] = []
static var _mats_o: Array[ShaderMaterial] = []

var local_authority := true
var orange := false           # the armoured car's turret: pure orange tracer
var owner_peer := 0

var _dir := Vector3.FORWARD
var _from := Vector3.ZERO
var _excl: Array[RID] = []
var _left := RANGE
var _flown := 0.0
var _up := Vector3.UP
var _outer: MeshInstance3D
var _mid: MeshInstance3D
var _core: MeshInstance3D
var _halo: MeshInstance3D
var _light: OmniLight3D
var _done := false
var _built := false
var _light_on := false


func setup(from: Vector3, dir: Vector3, exclude: Array, authority: bool, peer: int = 0) -> void:
	_from = from
	_dir = dir.normalized()
	_excl.clear()
	for r in exclude:
		if r is RID and (r as RID).is_valid():
			_excl.append(r)
	local_authority = authority
	owner_peer = peer


## Pooled factory: use this instead of HeliBullet.new() + add_child. Reuses a parked bullet when there is one.
static func spawn(root: Node, from: Vector3, dir: Vector3, exclude: Array, authority: bool, peer: int = 0, is_orange: bool = false) -> Node3D:
	var b = null
	while not _pool.is_empty() and b == null:
		var c = _pool.pop_back()
		if is_instance_valid(c) and c.get_parent() == null:
			b = c
	if b == null:
		b = load("res://weapons/HeliBullet.gd").new()
	b.orange = is_orange
	b.setup(from, dir, exclude, authority, peer)
	root.add_child(b)
	b._activate()
	return b


static func _make_mats() -> void:
	if not _mats.is_empty():
		return
	_shader = Shader.new()
	_shader.code = "shader_type spatial;\nrender_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled;\nuniform vec4 col : source_color = vec4(1.0);\nuniform float energy = 3.0;\nvoid fragment() { ALBEDO = col.rgb * energy; ALPHA = col.a; }\n"
	for spec in [[COL_OUTER, 2.5], [COL_MID, 4.0], [COL_CORE, 6.0], [Color(1.0, 0.25, 0.04, 0.9), 5.0]]:
		var m := ShaderMaterial.new()
		m.shader = _shader
		m.set_shader_parameter("col", spec[0])
		m.set_shader_parameter("energy", spec[1])
		_mats.append(m)


static func _make_mats_o() -> void:
	if not _mats_o.is_empty():
		return
	_make_mats()
	for spec in [[Color(1.0, 0.38, 0.0, 0.55), 2.5], [Color(1.0, 0.55, 0.04, 0.95), 4.0], [Color(1.0, 0.84, 0.4, 1.0), 6.0], [Color(1.0, 0.5, 0.05, 0.9), 5.0]]:
		var m := ShaderMaterial.new()
		m.shader = _shader
		m.set_shader_parameter("col", spec[0])
		m.set_shader_parameter("energy", spec[1])
		_mats_o.append(m)


func _ready() -> void:
	_build()


func _build() -> void:
	if _built:
		return
	_built = true
	top_level = true
	_make_mats()
	_make_mats_o()
	_outer = _box(_mats[0])
	_mid = _box(_mats[1])
	_core = _box(_mats[2])
	# soft glow ball at the head (a billboard quad with the shared radial glow texture)
	_halo = MeshInstance3D.new()
	_halo.mesh = _shared_quad()
	_halo.material_override = _halo_mat(false)
	_halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_halo)


static var _quad_one: QuadMesh


static func _shared_quad() -> QuadMesh:
	if _quad_one == null:
		_quad_one = QuadMesh.new()
		_quad_one.size = Vector2.ONE
	return _quad_one


## Called after add_child on every use (new or recycled bullet).
func _activate() -> void:
	_build()
	_done = false
	_left = RANGE
	_flown = 0.0
	visible = true
	set_physics_process(true)
	_up = Vector3.UP if absf(_dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
	var ms: Array[ShaderMaterial] = _mats_o if orange else _mats
	_outer.material_override = ms[0]
	_mid.material_override = ms[1]
	_core.material_override = ms[2]
	_halo.material_override = _halo_mat(orange)
	if not _light_on and _lights_alive < MAX_LIGHTS:
		_lights_alive += 1
		_light_on = true
		if _light == null:
			_light = OmniLight3D.new()
			_light.light_energy = 3.2
			_light.omni_range = 16.0
			_light.shadow_enabled = false
			add_child(_light)
		_light.light_color = Color(1.0, 0.5, 0.08) if orange else Color(1.0, 0.32, 0.08)
		_light.visible = true
	_place(_from)


## Park the bullet for reuse (deferred: it is called from inside _physics_process).
func _recycle() -> void:
	_done = true
	set_physics_process(false)
	visible = false
	_release_light()
	_park.call_deferred()


func _park() -> void:
	if get_parent() != null:
		get_parent().remove_child(self)
	if _pool.size() < POOL_MAX:
		_pool.append(self)
	else:
		queue_free()


func _release_light() -> void:
	if _light_on:
		_light_on = false
		_lights_alive = maxi(_lights_alive - 1, 0)
		if _light != null:
			_light.visible = false


static var _halo_material: StandardMaterial3D
static var _halo_material_o: StandardMaterial3D


static func _halo_mat(o: bool = false) -> StandardMaterial3D:
	if o:
		if _halo_material_o == null:
			_halo_material_o = _halo_mat(false).duplicate() as StandardMaterial3D
			_halo_material_o.albedo_color = Color(1.0, 0.5, 0.06, 1.0)
		return _halo_material_o
	if _halo_material == null:
		_halo_material = StandardMaterial3D.new()
		_halo_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_halo_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_halo_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA   # without it the glow texture's alpha is ignored and a square shows
		_halo_material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		_halo_material.albedo_texture = BulletFx._glow_texture()
		_halo_material.albedo_color = Color(1.0, 0.28, 0.05, 1.0)
		_halo_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_halo_material.no_depth_test = false
	return _halo_material


func _box(mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = BulletFx.unit_box()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


func _exit_tree() -> void:
	_release_light()


func _place(head: Vector3) -> void:
	var cam := get_viewport().get_camera_3d()
	var d: float = head.distance_to(cam.global_position) if cam != null else 10.0
	var thick := 0.05 + d * 0.0016          # grows with distance so the line is still visible far away
	var seg: float = clampf(_flown, 0.1, SEG)
	global_transform = Transform3D(Basis.looking_at(_dir, _up), head)
	for e in [[_outer, 3.4], [_mid, 1.8], [_core, 0.8]]:
		var mi: MeshInstance3D = e[0]
		var k: float = e[1]
		mi.scale = Vector3(thick * k, thick * k, seg)
		mi.position = Vector3(0.0, 0.0, seg * 0.5)   # the line trails behind the head (-Z is forward for looking_at)
	_halo.scale = Vector3.ONE * (0.9 + d * 0.012)


func _physics_process(delta: float) -> void:
	if _done:
		return
	var step := SPEED * delta
	var from := global_position
	var to := from + _dir * step
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = MASK
	if not _excl.is_empty():
		q.exclude = _excl
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if not hit.is_empty():
		_done = true
		_impact(hit)
		_recycle()
		return
	_left -= step
	_flown += step
	if _left <= 0.0:
		_recycle()
		return
	_place(to)


# ───────────────────────────── hit ─────────────────────────────

func _impact(hit: Dictionary) -> void:
	var root := get_tree().current_scene
	if root == null:
		return
	var pos: Vector3 = hit["position"]
	var n: Vector3 = hit["normal"]
	var col = hit["collider"]
	_hit_fx(root, pos, n)
	if not local_authority or col == null or not is_instance_valid(col):
		return
	var lan := get_tree().get_first_node_in_group("lan_net")
	var is_person := false
	if col.has_method("npc_hit"):
		# a citizen: dies at once
		col.npc_hit("head", 999.0, _dir, pos)
		BulletFx.blood(root, pos, _dir)
		return
	var cop: Variant = col.get("bot_owner")
	if cop != null and is_instance_valid(cop) and cop.has_method("take_hit"):
		cop.take_hit(999.0, "chest", _dir, null)   # police on foot (heli gun and armoured turret)
		BulletFx.blood(root, pos, _dir)
		return
	if col is PoliceVehicle:
		(col as PoliceVehicle).heavy_hit()
		return
	if col.has_method("zone_for_shape"):
		# another player: one bullet = dead (the victim's device applies it, LanNet clamps a hit to 150)
		var zone: String = col.zone_for_shape(int(hit["shape"]))
		if lan != null and lan.has_method("send_hit") and col.has_method("peer_id"):
			lan.call("send_hit", int(col.peer_id()), KILL_DAMAGE, zone, _dir, "heli_gun")
		if lan != null and lan.has_method("send_impact"):
			lan.call("send_impact", pos, _dir, 2)
		BulletFx.blood(root, pos, _dir)
		is_person = true
	if is_person:
		return
	if col.has_method("bullet_hit_at"):
		col.call("bullet_hit_at", pos, 5000.0)   # another helicopter: destroyed at once
	# cars (players' cars + traffic): thrown, flipped, the driver dies
	var node: Node = col as Node
	var depth := 0
	while node != null and depth < 5:
		if (node.is_in_group("traffic_cars") or node.is_in_group("cars")) and node.has_method("blast_hit"):
			var dmx := node.get_node_or_null("CarDamage")
			if dmx != null and dmx.has_method("net_origin"):
				dmx.call("net_origin")   # I decided this hit: I burn / explode the car
			node.call("blast_hit", pos, owner_peer)
			if lan != null and lan.has_method("send_car_blast"):
				lan.call("send_car_blast", node, pos, owner_peer)   # the others replay it on their copy of the car
			break
		node = node.get_parent()
		depth += 1
	# blocks / crates / anything with hit points: destroyed
	if col.has_method("take_damage"):
		col.call("take_damage", 9999.0)
		if lan != null and lan.has_method("send_world_damage"):
			lan.call("send_world_damage", col, 9999.0)
	elif col is RigidBody3D:
		(col as RigidBody3D).apply_impulse(_dir * 40.0 * maxf((col as RigidBody3D).mass, 0.5), pos - (col as Node3D).global_position)
	if lan != null and lan.has_method("send_impact"):
		lan.call("send_impact", pos, n, 1)


static var _hit_q: QuadMesh


static func _hit_quad() -> QuadMesh:
	if _hit_q == null:
		_hit_q = QuadMesh.new()
		_hit_q.size = Vector2.ONE * 1.6
	return _hit_q


## Sparks + a short orange flash where the round lands (visual only, every device).
func _hit_fx(root: Node, pos: Vector3, n: Vector3) -> void:
	BulletFx.impact(root, pos, n, null)   # the surface decides: sparks + light only on metal (30% on stone), smoke / dust elsewhere
	var f := MeshInstance3D.new()
	f.mesh = _hit_quad()
	f.material_override = _halo_mat()
	f.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(f)
	f.global_position = pos + n * 0.1
	root.get_tree().create_timer(0.09).timeout.connect(func() -> void:
		if is_instance_valid(f):
			f.queue_free())
