class_name SeatedDriver
extends Node3D
## A driver sitting in a traffic / police car: a REAL citizen model (assets/npc/npc_01..04.glb, the same people as the walking citizens) frozen in a sitting
## pose and baked into ONE static mesh per model (MeshInstance3D.bake_mesh_from_current_skeleton_pose): NO skeleton, NO animation player, NO AI, no per-frame
## work at all. The baked meshes are shared by all drivers (4 in memory); only the shirt colour differs per driver. If a model cannot be baked, the old simple
## body (capsules + a sphere head that turns now and then) is used instead. He cannot get out. A bullet that passes through his seat (test_shot) kills him: the head drops on the wheel, the body
## leans forward (kill) and the owner car stops (TrafficCar / PoliceVehicle.shoot_driver). revive() = a new driver for a recycled car.
##
## Local space = the node that carries him (the car model): +Y up, front = -Z. This node is the hip point of the seat.

const HALF := Vector3(0.30, 0.52, 0.30)         # hit box (half size) around hip + (0, 0.50, 0)
const LOOK_MAX := 0.75                          # rad: how far the head turns
const SHIRTS: Array[Color] = [Color(0.22, 0.28, 0.36), Color(0.55, 0.18, 0.16), Color(0.82, 0.82, 0.78), Color(0.20, 0.38, 0.26), Color(0.30, 0.26, 0.20), Color(0.12, 0.12, 0.14)]
const SKINS: Array[Color] = [Color(0.85, 0.66, 0.52), Color(0.70, 0.52, 0.38), Color(0.55, 0.38, 0.27), Color(0.92, 0.76, 0.64)]
const SEAT_LIFT := 0.12                         # the pelvis of the real body sits this far above the seat point
const PANTS := Color(0.16, 0.18, 0.24)
static var _baked: Dictionary = {}              # citizen id -> {"mesh", "xf" (body transform in seat space), "head" (head bone in seat space)}; {} = could not be baked
static var _tints: Dictionary = {}              # "id_kind_colour" -> tinted copy of the citizen's material
static var _body_mesh: ArrayMesh = null
static var _head_mesh: SphereMesh = null
static var _mats: Dictionary = {}

var dead: bool = false
var _torso: Node3D
var _head: Node3D
var _yaw: float = 0.0
var _yaw_to: float = 0.0
var _t: float = 0.0
var _skip: int = 0


## Puts a driver into `host` (the car model) with his hips at `seat` (host space). shirt/skin = -1: random.
static func attach(host: Node3D, seat: Vector3, shirt: Color = Color(-1, 0, 0), cap: bool = false) -> SeatedDriver:
	var d := SeatedDriver.new()
	d.name = "SeatedDriver"
	d.position = seat
	host.add_child(d)
	d._build(shirt if shirt.r >= 0.0 else SHIRTS[randi() % SHIRTS.size()], SKINS[randi() % SKINS.size()], cap)
	return d


static func _material(c: Color) -> StandardMaterial3D:
	var k: int = c.to_rgba32()
	if not _mats.has(k):
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = 0.9
		_mats[k] = m
	return _mats[k]


static func _make_meshes() -> void:
	if _body_mesh != null:
		return
	var st := SurfaceTool.new()
	var torso := CapsuleMesh.new()
	torso.radius = 0.21
	torso.height = 0.66
	torso.radial_segments = 8
	torso.rings = 2
	st.append_from(torso, 0, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.33, 0.0)))
	var arm := CapsuleMesh.new()
	arm.radius = 0.065
	arm.height = 0.5
	arm.radial_segments = 6
	arm.rings = 1
	for sx in [-1.0, 1.0]:   # both hands forward on the wheel
		var b := Basis(Vector3.RIGHT, deg_to_rad(-62.0))
		st.append_from(arm, 0, Transform3D(b, Vector3(sx * 0.25, 0.42, -0.17)))
	_body_mesh = st.commit()
	_head_mesh = SphereMesh.new()
	_head_mesh.radius = 0.115
	_head_mesh.height = 0.25
	_head_mesh.radial_segments = 10
	_head_mesh.rings = 5


## One citizen model frozen in a sitting pose. Needs the model inside the scene tree for a moment (the skin is resolved there), so it is hung under the
## root, baked and freed again - once per model. {} (and the simple body) if anything is missing.
static func _bake(id: int) -> Dictionary:
	if _baked.has(id):
		return _baked[id]
	var tree := Engine.get_main_loop() as SceneTree
	var path: String = NpcCatalog.path_of(id)
	if tree == null or tree.root == null or not ResourceLoader.exists(path):
		return {}
	var ps := load(path) as PackedScene
	if ps == null:
		_baked[id] = {}
		return {}
	var model := ps.instantiate() as Node3D
	if model == null:
		_baked[id] = {}
		return {}
	model.visible = false
	tree.root.add_child(model)
	if not model.is_inside_tree():   # the root was busy: try again the next time
		model.free()
		return {}
	var res: Dictionary = _bake_model(model)
	tree.root.remove_child(model)
	model.free()
	_baked[id] = res
	return res


static func _bake_model(model: Node3D) -> Dictionary:
	var skel: Skeleton3D = null
	for n in model.find_children("*", "Skeleton3D", true, false):
		skel = n as Skeleton3D
		break
	var mi: MeshInstance3D = null
	for n in model.find_children("*", "MeshInstance3D", true, false):
		mi = n as MeshInstance3D
		break
	if skel == null or mi == null or mi.mesh == null:
		return {}
	var hips: int = skel.find_bone("Hips")
	var head: int = skel.find_bone("Head")
	if hips < 0 or head < 0:
		return {}
	skel.reset_bone_poses()
	_pose_seated(skel)
	skel.force_update_all_bone_transforms()
	var baked: ArrayMesh = _cpu_bake(mi, skel)   # own CPU skinning: bake_mesh_from_current_skeleton_pose() read the REST pose (T-pose, arms out, legs straight) because the renderer had not received the new bone poses yet
	if baked == null or baked.get_surface_count() == 0:
		baked = mi.bake_mesh_from_current_skeleton_pose()
	if baked == null or baked.get_surface_count() == 0:
		return {}
	for sidx in mini(mi.mesh.get_surface_count(), baked.get_surface_count()):   # the baked mesh must keep the citizen's materials
		if baked.surface_get_material(sidx) == null:
			baked.surface_set_material(sidx, mi.mesh.surface_get_material(sidx))
	var inv: Transform3D = model.global_transform.affine_inverse()
	var hips_p: Vector3 = (inv * skel.global_transform * skel.get_bone_global_pose(hips)).origin
	var head_p: Vector3 = (inv * skel.global_transform * skel.get_bone_global_pose(head)).origin
	var seat_t := Transform3D(Basis(Vector3.UP, PI), Vector3(0.0, SEAT_LIFT, 0.0)) * Transform3D(Basis.IDENTITY, -hips_p)   # the model looks +Z, the car looks -Z
	var rel: Transform3D = inv * mi.global_transform
	return {"mesh": baked, "xf": seat_t * rel, "head": seat_t * head_p}


## CPU skinning of the citizen mesh with the CURRENT bone poses of `skel` (mesh-instance space). Works without the renderer, so the sitting pose is always the one
## that _pose_seated set. null = the mesh has no skin / bone data.
static func _cpu_bake(mi: MeshInstance3D, skel: Skeleton3D) -> ArrayMesh:
	var skin: Skin = mi.skin
	if skin == null or mi.mesh == null:
		return null
	var n: int = skin.get_bind_count()
	var xf: Array[Transform3D] = []
	for bi in n:
		var bone: int = skin.get_bind_bone(bi)
		if bone < 0:
			bone = skel.find_bone(skin.get_bind_name(bi))
		xf.append(skel.get_bone_global_pose(bone) * skin.get_bind_pose(bi) if bone >= 0 else Transform3D.IDENTITY)
	var to_mi: Transform3D = mi.global_transform.affine_inverse() * skel.global_transform
	var out := ArrayMesh.new()
	for sidx in mi.mesh.get_surface_count():
		var arr: Array = mi.mesh.surface_get_arrays(sidx)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var bones = arr[Mesh.ARRAY_BONES]
		var weights = arr[Mesh.ARRAY_WEIGHTS]
		if verts.is_empty() or bones == null or weights == null or (bones as PackedInt32Array).is_empty():
			return null
		var bn: PackedInt32Array = bones
		var wt: PackedFloat32Array = weights
		var per: int = bn.size() / verts.size()
		var nrm = arr[Mesh.ARRAY_NORMAL]
		var has_n: bool = nrm != null and (nrm as PackedVector3Array).size() == verts.size()
		var nv := PackedVector3Array()
		nv.resize(verts.size())
		var nn := PackedVector3Array()
		if has_n:
			nn.resize(verts.size())
		for v in verts.size():
			var p := Vector3.ZERO
			var q := Vector3.ZERO
			for k in per:
				var w: float = wt[v * per + k]
				if w <= 0.0:
					continue
				var t: Transform3D = xf[clampi(bn[v * per + k], 0, n - 1)]
				p += w * (t * verts[v])
				if has_n:
					q += w * (t.basis * (nrm as PackedVector3Array)[v])
			nv[v] = to_mi * p
			if has_n:
				nn[v] = (to_mi.basis * q).normalized()
		arr[Mesh.ARRAY_VERTEX] = nv
		if has_n:
			arr[Mesh.ARRAY_NORMAL] = nn
		arr[Mesh.ARRAY_TANGENT] = null
		arr[Mesh.ARRAY_BONES] = null
		arr[Mesh.ARRAY_WEIGHTS] = null
		out.add_surface_from_arrays(mi.mesh.surface_get_primitive_type(sidx), arr)
		out.surface_set_material(sidx, mi.mesh.surface_get_material(sidx))
	return out


## The citizen rig is NOT identity at rest (the upper legs are flipped 180 deg about Z, the shoulders are twisted), so the angles below were solved against
## the real rest pose of assets/npc/npc_0x.glb (the character looks +Z): thighs forward, shins DOWN to the floor, upper arms in, hands forward on the wheel.
static func _pose_seated(skel: Skeleton3D) -> void:
	_turn(skel, "LeftUpLeg", Basis(Vector3.RIGHT, deg_to_rad(-88.0)))
	_turn(skel, "RightUpLeg", Basis(Vector3.RIGHT, deg_to_rad(-88.0)))
	_turn(skel, "LeftLeg", Basis(Vector3.RIGHT, deg_to_rad(-86.0)))
	_turn(skel, "RightLeg", Basis(Vector3.RIGHT, deg_to_rad(-86.0)))
	_turn(skel, "LeftArm", Basis(Vector3.BACK, deg_to_rad(90.0)) * Basis(Vector3.RIGHT, deg_to_rad(30.0)))
	_turn(skel, "RightArm", Basis(Vector3.BACK, deg_to_rad(-90.0)) * Basis(Vector3.RIGHT, deg_to_rad(30.0)))
	_turn(skel, "LeftForeArm", Basis(Vector3.RIGHT, deg_to_rad(-30.0)))
	_turn(skel, "RightForeArm", Basis(Vector3.RIGHT, deg_to_rad(-30.0)))


static func _turn(skel: Skeleton3D, bone: String, extra: Basis) -> void:
	var b: int = skel.find_bone(bone)
	if b < 0:
		return
	var rest: Quaternion = skel.get_bone_rest(b).basis.get_rotation_quaternion()
	skel.set_bone_pose_rotation(b, extra.get_rotation_quaternion() * rest)


## Shirt / trousers colour on the shared baked body (one tinted material per model and colour).
static func _tint(body: MeshInstance3D, id: int, shirt: Color) -> void:
	var m: Mesh = body.mesh
	var count: int = m.get_surface_count()
	for sidx in count:
		var base := m.surface_get_material(sidx) as BaseMaterial3D
		if base == null:
			continue
		var kind: String = String(base.resource_name)
		if kind != "top" and kind != "bottom" and count == 4:
			kind = ["skin", "hair", "top", "bottom"][sidx]
		if kind != "top" and kind != "bottom":
			continue
		var c: Color = shirt if kind == "top" else PANTS
		var key: String = "%d_%s_%d" % [id, kind, c.to_rgba32()]
		if not _tints.has(key):
			var t := base.duplicate() as BaseMaterial3D
			t.albedo_color = c
			_tints[key] = t
		body.set_surface_override_material(sidx, _tints[key])


func _build(shirt: Color, skin: Color, cap: bool) -> void:
	var ids: Array = NpcCatalog.ids()
	var id: int = int(ids[randi() % ids.size()]) if not ids.is_empty() else 1
	var baked: Dictionary = _bake(id)
	if baked.is_empty():
		_build_simple(shirt, skin, cap)
		return
	_make_meshes()
	_torso = Node3D.new()   # pivot = the hips: the body leans forward from here when he dies
	add_child(_torso)
	var body := MeshInstance3D.new()
	body.mesh = baked["mesh"]
	body.transform = baked["xf"]
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.set_meta("no_dent", true)
	_tint(body, id, shirt)
	_torso.add_child(body)
	if cap:   # police: a dark cap on the real head
		var cm := MeshInstance3D.new()
		cm.mesh = _head_mesh
		cm.material_override = _material(Color(0.05, 0.07, 0.14))
		cm.position = (baked["head"] as Vector3) + Vector3(0.0, 0.17, 0.0)
		cm.scale = Vector3(1.08, 0.55, 1.08)
		cm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cm.set_meta("no_dent", true)
		_torso.add_child(cm)
	set_process(false)   # a frozen body: nothing to do per frame


## The old cheap body (capsules + a turning head): only when the citizen model of this driver could not be baked.
func _build_simple(shirt: Color, skin: Color, cap: bool) -> void:
	_make_meshes()
	_torso = Node3D.new()   # pivot = the hips: the body leans forward from here when he dies
	add_child(_torso)
	var body := MeshInstance3D.new()
	body.mesh = _body_mesh
	body.material_override = _material(shirt)
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.set_meta("no_dent", true)
	_torso.add_child(body)
	_head = Node3D.new()    # pivot = the neck
	_head.position = Vector3(0.0, 0.70, 0.0)
	_torso.add_child(_head)
	var hm := MeshInstance3D.new()
	hm.mesh = _head_mesh
	hm.material_override = _material(skin)
	hm.position = Vector3(0.0, 0.12, 0.0)
	hm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hm.set_meta("no_dent", true)
	_head.add_child(hm)
	if cap:   # police: a dark cap = the head mesh again, flattened, a little bigger on top
		var cm := MeshInstance3D.new()
		cm.mesh = _head_mesh
		cm.material_override = _material(Color(0.05, 0.07, 0.14))
		cm.position = Vector3(0.0, 0.19, 0.0)
		cm.scale = Vector3(1.08, 0.55, 1.08)
		cm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		cm.set_meta("no_dent", true)
		_head.add_child(cm)
	_yaw_to = randf_range(-0.3, 0.3)


func _process(delta: float) -> void:
	if _head == null or dead or not is_visible_in_tree():
		return
	_skip += 1
	if _skip < 3:   # the head does not need every frame
		_t -= delta
		return
	_skip = 0
	_t -= delta
	if _t <= 0.0:
		_t = randf_range(1.5, 4.5)
		_yaw_to = randf_range(-LOOK_MAX, LOOK_MAX)
	_yaw = lerpf(_yaw, _yaw_to, 0.12)
	_head.rotation.y = _yaw


## Does the bullet that touched the car at world_pos (travelling along dir) go through his seat? (segment 3 m long vs his box, host space)
func test_shot(world_pos: Vector3, dir: Vector3) -> bool:
	if dead or not is_inside_tree():
		return false
	var xf: Transform3D = global_transform
	var inv: Transform3D = xf.affine_inverse()
	var a: Vector3 = inv * (world_pos - dir.normalized() * 0.4)
	var b: Vector3 = inv * (world_pos + dir.normalized() * 3.0)
	var c := Vector3(0.0, 0.50, 0.0)
	var lo: Vector3 = c - HALF
	var hi: Vector3 = c + HALF
	var d: Vector3 = b - a
	var t0 := 0.0
	var t1 := 1.0
	for i in 3:
		if absf(d[i]) < 0.00001:
			if a[i] < lo[i] or a[i] > hi[i]:
				return false
		else:
			var u: float = (lo[i] - a[i]) / d[i]
			var v: float = (hi[i] - a[i]) / d[i]
			if u > v:
				var tmp := u
				u = v
				v = tmp
			t0 = maxf(t0, u)
			t1 = minf(t1, v)
			if t0 > t1:
				return false
	return true


## He is hit: the body falls forward, the head drops on the steering wheel and stays there.
func kill() -> void:
	if dead:
		return
	dead = true
	_torso.rotation.x = deg_to_rad(-32.0)
	if _head != null:
		_head.rotation = Vector3(deg_to_rad(-52.0), randf_range(-0.35, 0.35), randf_range(-0.2, 0.2))


func revive() -> void:
	dead = false
	_torso.rotation = Vector3.ZERO
	if _head != null:
		_head.rotation = Vector3.ZERO
	_yaw = 0.0
	_yaw_to = randf_range(-0.3, 0.3)
