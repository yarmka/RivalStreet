extends RefCounted
## Bullet wounds that STAY on a citizen's body: a dark-red blood patch is stuck to the bone nearest to the hit zone (BoneAttachment3D), so it follows every
## animation, flinch and the ragdoll. The patch grows for half a second, a wound that was hit again gets a bigger / second patch (at most MAX_PER_NPC per body,
## the oldest goes first). One shared material, quads only: nothing per frame.

const BloodStains = preload("res://world/BloodStains.gd")
const MAX_PER_NPC: int = 6
const BONES: Dictionary = {
	"head": ["Head"], "chest": ["Spine2", "Spine1"], "abdomen": ["Spine", "Hips"],
	"arm": ["LeftArm", "RightArm"], "leg": ["LeftUpLeg", "RightUpLeg", "LeftLeg", "RightLeg"],
}
const PREFIXES: Array[String] = ["", "mixamorig_", "mixamorig:", "mixamorig"]
static var _mat: StandardMaterial3D = null


static func _bone_of(skel: Skeleton3D, zone: String, world_pos: Vector3) -> int:
	var best: int = -1
	var best_d: float = INF
	for nm in BONES.get(zone, ["Spine2"]):
		for pr in PREFIXES:
			var id: int = skel.find_bone(pr + String(nm))
			if id < 0:
				continue
			var d: float = (skel.global_transform * skel.get_bone_global_pose(id).origin).distance_to(world_pos)
			if d < best_d:
				best_d = d
				best = id
			break
	return best


static func add(skel: Skeleton3D, zone: String, world_pos: Vector3, dir: Vector3) -> void:
	if skel == null or not is_instance_valid(skel) or not skel.is_inside_tree():
		return
	BloodStains.warm_up()
	if BloodStains._tex.is_empty():
		return
	var bone: int = _bone_of(skel, zone, world_pos)
	if bone < 0:
		return
	var bname: String = skel.get_bone_name(bone)
	var att := skel.get_node_or_null("Wound_" + bname) as BoneAttachment3D
	if att == null:
		att = BoneAttachment3D.new()
		att.name = "Wound_" + bname
		att.bone_name = bname
		skel.add_child(att)
	var list: Array = []
	for s in skel.get_children():
		if s is BoneAttachment3D and String(s.name).begins_with("Wound_"):
			for q in s.get_children():
				list.append(q)
	while list.size() >= MAX_PER_NPC:
		var old = list.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	if _mat == null:
		_mat = StandardMaterial3D.new()
		_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mat.roughness = 0.25
		_mat.metallic_specular = 0.7
		_mat.albedo_texture = BloodStains._tex[0]
		_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_OPAQUE_ONLY
	var quad := MeshInstance3D.new()
	var qm := QuadMesh.new()
	var sz: float = randf_range(0.10, 0.17) * (1.4 if zone == "abdomen" or zone == "chest" else 1.0)
	qm.size = Vector2(sz, sz)
	quad.mesh = qm
	quad.material_override = _mat
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	att.add_child(quad)
	var n: Vector3 = (-dir).normalized() if dir.length_squared() > 0.01 else Vector3.BACK   # the patch faces the shooter
	var b: Basis = Basis.looking_at(-n, Vector3.UP) if absf(n.dot(Vector3.UP)) < 0.95 else Basis.IDENTITY
	b = b * Basis(Vector3.BACK, randf() * TAU)
	quad.global_transform = Transform3D(b, world_pos + n * 0.012)
	quad.scale = Vector3.ONE * 0.3
	var tw := quad.create_tween()
	tw.tween_property(quad, "scale", Vector3.ONE, 0.6).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
