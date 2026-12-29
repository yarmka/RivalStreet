class_name CharacterSkin
extends RefCounted
## يركّب مجسّماً بديلاً (SWAT ...) على هيكل Y Bot نفسه — لا يغيّر رؤوس المجسم إطلاقاً.
## كل التعديل في الـ inverse bind لكل عظمة، ويُحسب مرة عند التركيب من:
##   - اتجاه كل عظمة (مفصلها -> مفصل ابنها) في المجسم الأصلي (SwatBoneData.gd)
##   - اتجاه العظمة نفسها في وضعية الراحة الحقيقية لـ Y Bot (Skeleton3D.get_bone_global_rest، سم)
## فتُدار العظمة من وضعية A إلى وضعية T، وتُمطّ على طول العظمة لتنطبق المفاصل بلا شقوق.

## ===== القيمة الثابتة لتصغير SWAT (1.0 = بحجم Y Bot). غيّرها هنا فقط. =====
## ملاحظة: Player يقصّ سرعة تشغيل الأنيميشن بين 0.3 و3.0، فلا تنزل عن ~0.35.
## تغيير القيمة يُطبَّق عند إعادة تشغيل اللعبة.
const SWAT_SCALE: float = 1.0

## ===== مفتاح الهيكل الأصلي لـ SWAT =====
## true  = هيكل SWAT الأصلي (swat_orig.glb) يتحرك بنسخ وضعية Y Bot الخفي (SwatRetarget.gd).
## false = الطريقة القديمة (swat_skin.glb المخبوز على هيكل Y Bot).
const SWAT_ORIGINAL_RIG: bool = true # (الطريقة القديمة المخبوزة حُذف ملفها؛ لا تغيّرها)
const RIG_NODE := &"SwatOriginalRig"

## ===== Ch18 (شخصية Mixamo، هيكل أصلي يُحرَّك بنفس SwatRetarget) =====
## 1.0 = بحجم Y Bot (الارتفاع يُطابَق تلقائياً بنسبة ارتفاع Hips). غيّرها هنا فقط؛ لا تنزل عن ~0.35.
const CH18_SCALE: float = 1.0

## ===== Ch08 (شخصية Mixamo بنفس عظام SWAT الـ65: نفس SwatBoneData، هيكل أصلي يُحرَّك بنفس SwatRetarget) =====
## 1.0 = بحجم Y Bot (الارتفاع يُطابَق تلقائياً بنسبة ارتفاع Hips). غيّرها هنا فقط؛ لا تنزل عن ~0.35.
const CH08_SCALE: float = 1.0

## ===== Ch15 (شخصية Mixamo بنفس عظام SWAT الـ65: نفس SwatBoneData) =====
const CH15_SCALE: float = 1.0

const SKINS: Dictionary = {
	&"ybot": {"scale": 1.0, "tint": true},
	&"swat": {"scale": SWAT_SCALE, "tint": false, "orig_glb": "res://assets/characters/swat/swat_orig.glb", "chest_clear": 0.09, "hand_front": 0.25},
	&"ch18": {"scale": CH18_SCALE, "tint": false, "orig_glb": "res://assets/characters/ch18/ch18_orig.glb", "chest_clear": 0.05, "hand_front": 0.22},
	&"ch08": {"scale": CH08_SCALE, "tint": false, "orig_glb": "res://assets/characters/ch08/ch08_orig.glb", "chest_clear": 0.07, "hand_front": 0.23},
	&"ch15": {"scale": CH15_SCALE, "tint": false, "orig_glb": "res://assets/characters/ch15/ch15_orig.glb", "chest_clear": 0.09, "hand_front": 0.25},
}
const BoneData := preload("res://assets/characters/swat/SwatBoneData.gd")
const Ch18Data := preload("res://assets/characters/ch18/Ch18BoneData.gd")
const PREFIXES: Array[String] = ["mixamorig_", "mixamorig:", "mixamorig1_", ""]
const META := &"custom_skin_mesh"
const _UNUSED_FIXED_CHILD: Dictionary = {
	"Hips": "Spine", "Spine": "Spine1", "Spine1": "Spine2", "Spine2": "Neck", "Neck": "Head", "Head": "HeadTop_End",
	"LeftShoulder": "LeftArm", "LeftArm": "LeftForeArm", "LeftForeArm": "LeftHand", "LeftHand": "LeftHandMiddle1",
	"RightShoulder": "RightArm", "RightArm": "RightForeArm", "RightForeArm": "RightHand", "RightHand": "RightHandMiddle1",
	"LeftUpLeg": "LeftLeg", "LeftLeg": "LeftFoot", "LeftFoot": "LeftToeBase", "LeftToeBase": "LeftToe_End",
	"RightUpLeg": "RightLeg", "RightLeg": "RightFoot", "RightFoot": "RightToeBase", "RightToeBase": "RightToe_End",
}

## ارتفاع Hips في المجسم المخبوز (سم) — نفس ارتفاع Hips عند Y Bot في وضعية الراحة.
const BAKED_HIPS_Y: float = 99.79

static var _mesh_cache: Dictionary = {}


static func normalize_id(id: StringName) -> StringName:
	return id if SKINS.has(id) else &"ybot"


static func scale_of(id: StringName) -> float:
	return float(SKINS[normalize_id(id)]["scale"])


## أسماء/آباء عظام الهيكل الأصلي للسكن (ترتيب هرمي) — تُمرَّر لـ SwatRetarget.
static func bone_names(id: StringName) -> Array:
	return Ch18Data.NAMES if normalize_id(id) == &"ch18" else BoneData.NAMES


static func bone_parents(id: StringName) -> Array:
	return Ch18Data.PARENT if normalize_id(id) == &"ch18" else BoneData.PARENT


## قيم ضبط خاصة بكل سكن (تستعملها تمريرة سلاح WeaponArmIK): chest_clear = إبعاد السلاح عن الصدر (م)، hand_front = نصف قطر الصدر الأمامي لحماية اليد (م).
static func ik_value(id: StringName, key: String, default: float) -> float:
	return float(SKINS[normalize_id(id)].get(key, default))


static func tints_profile(id: StringName) -> bool:
	return bool(SKINS[normalize_id(id)]["tint"])


## يركّب السكن `id` على الهيكل. Y Bot = يعيد إظهار مجسم Y Bot الأصلي. يرجع MeshInstance3D أو null.
static func apply(skel: Skeleton3D, id: StringName) -> MeshInstance3D:
	if skel == null:
		return null
	id = normalize_id(id)
	var holder: Node = skel.get_parent() if skel.get_parent() != null else skel
	for old in holder.find_children("*", "MeshInstance3D", true, false):
		if old.has_meta(META):
			old.get_parent().remove_child(old)
			old.queue_free()
	var old_rig: Node = holder.get_node_or_null(NodePath(String(RIG_NODE)))
	if old_rig != null:
		holder.remove_child(old_rig)
		old_rig.queue_free()
	var data: Dictionary = SKINS[id]
	if not data.has("orig_glb"):
		_set_original_visible(holder, true)
		return null
	if data.has("orig_glb"):
		return _apply_original(skel, holder, id)
	var mesh: Mesh = _mesh_for(id)
	var skin: Skin = _make_skin(skel)
	if mesh == null or skin == null:
		_set_original_visible(holder, true)
		return null
	_set_original_visible(holder, false)
	var node := MeshInstance3D.new()
	node.name = "Skin_" + String(id)
	node.set_meta(META, true)
	skel.add_child(node)
	node.skeleton = NodePath("..")
	node.mesh = mesh
	node.skin = skin
	var ku: float = unit_factor(skel)
	node.custom_aabb = AABB(Vector3(-110.0, -10.0, -110.0) * ku, Vector3(220.0, 210.0, 220.0) * ku) # فضاء الهيكل
	return node


static var _orig_cache: Dictionary = {}   # skin id -> PackedScene of its original glb


## الهيكل الأصلي: يضيف هيكل SWAT كأخ لهيكل Y Bot (نفس الأب)، بحجم f = نسبة ارتفاع Hips، ويُحرَّك بـ SwatRetarget.
static func _apply_original(skel: Skeleton3D, holder: Node, id: StringName) -> MeshInstance3D:
	var ps: PackedScene = _orig_cache.get(id) as PackedScene   # held here: without it the glb (and its ~28 textures) is read from disk again for EVERY new SWAT cop (1-3 s freeze + 10-60 MB of duplicate resources)
	if ps == null:
		ps = ResourceTrace.load_res(String(SKINS[id]["orig_glb"])) as PackedScene
		if ps != null:
			_orig_cache[id] = ps
	if ps == null:
		push_error("CharacterSkin: تعذّر تحميل " + String(SKINS[id]["orig_glb"]))
		_set_original_visible(holder, true)
		return null
	var inst := ps.instantiate() as Node3D
	var sskel: Skeleton3D = null
	for n in inst.find_children("*", "Skeleton3D", true, false):
		sskel = n as Skeleton3D
		break
	var yh: int = _find_bone(skel, "Hips")
	var sh: int = -1
	if sskel != null:
		sh = _find_bone(sskel, "Hips")
	if sskel == null or yh < 0 or sh < 0:
		push_error("CharacterSkin: هيكل SWAT الأصلي أو عظمة Hips غير موجودة.")
		inst.free()
		_set_original_visible(holder, true)
		return null
	var sy: float = absf(sskel.get_bone_global_rest(sh).origin.y)
	if sy < 0.0001:
		inst.free()
		_set_original_visible(holder, true)
		return null
	var f: float = absf(skel.get_bone_global_rest(yh).origin.y) / sy
	inst.name = String(RIG_NODE)
	inst.set_meta("skin_id", id) # WeaponArmIK يقرأه ليختار قيم الصدر/اليد لهذا السكن
	holder.add_child(inst) # بعد هيكل Y Bot في الشجرة: يُعالَج بعده
	inst.transform = skel.transform * Transform3D(Basis.from_scale(Vector3(f, f, f)), Vector3.ZERO)
	var first: MeshInstance3D = null
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		m.set_meta(META, true) # حتى لا يخفيها _set_original_visible
		m.custom_aabb = AABB(Vector3(-1.6, -0.3, -1.6), Vector3(3.2, 2.8, 3.2)) # فضاء هيكل SWAT (متر)
		if first == null:
			first = m
	var mod := SwatRetarget.new()
	mod.name = "SwatRetarget"
	mod.source = skel
	mod.ratio = f
	mod.bone_names = bone_names(id)
	mod.bone_parents = bone_parents(id)
	sskel.add_child(mod)
	sskel.modifier_callback_mode_process = skel.modifier_callback_mode_process
	sskel.process_priority = 100
	sskel.process_physics_priority = 100
	_set_original_visible(holder, false)
	return first


static func _set_original_visible(holder: Node, on: bool) -> void:
	for mi in holder.find_children("*", "MeshInstance3D", true, false):
		if not mi.has_meta(META):
			(mi as MeshInstance3D).visible = on


static func _mesh_for(id: StringName) -> Mesh:
	if _mesh_cache.has(id):
		return _mesh_cache[id]
	var ps := ResourceTrace.load_res(String(SKINS[id]["glb"])) as PackedScene
	if ps == null:
		push_error("CharacterSkin: تعذّر تحميل " + String(SKINS[id]["glb"]))
		return null
	var inst: Node = ps.instantiate()
	var mesh: Mesh = null
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		mesh = (mi as MeshInstance3D).mesh
		break
	inst.free()
	_mesh_cache[id] = mesh
	return mesh


## معامل وحدة الهيكل: 1.0 إذا كان هيكل Y Bot بالسنتيمتر (كما خُبز المجسم)، 0.01 إذا استورده Godot بالمتر.
## يُقرَّب لأقرب قوة عشرة حتى لا تؤثر فروقات بسيطة في ارتفاع Hips على الحجم.
static func unit_factor(skel: Skeleton3D) -> float:
	var hips := _find_bone(skel, "Hips")
	if hips < 0:
		return 1.0
	var hy: float = absf(skel.get_bone_global_rest(hips).origin.y)
	if hy < 0.0001:
		return 1.0
	return pow(10.0, roundf(log(hy / BAKED_HIPS_Y) / log(10.0)))


static func _find_bone(skel: Skeleton3D, short_name: String) -> int:
	for p in PREFIXES:
		var i := skel.find_bone(p + short_name)
		if i >= 0:
			return i
	return -1


## المجسم مخبوز مسبقاً (tools/swat_pipeline/build_swat.py) على وضعية T الخاصة بـ Y Bot (سم)،
## مع مراعاة التواء العظام وتسطيح القدمين، فالـ bind هنا هو معكوس وضعية الراحة فقط.
static func _make_skin(skel: Skeleton3D) -> Skin:
	var skin := Skin.new()
	var k: float = unit_factor(skel)
	var unit := Transform3D(Basis.from_scale(Vector3(k, k, k)), Vector3.ZERO)
	for nm in BoneData.NAMES:
		var id := _find_bone(skel, nm)
		if id < 0:
			push_error("CharacterSkin: العظمة %s غير موجودة في هيكل الشخصية." % nm)
			return null
		skin.add_named_bind(skel.get_bone_name(id), skel.get_bone_global_rest(id).affine_inverse() * unit)
	return skin
