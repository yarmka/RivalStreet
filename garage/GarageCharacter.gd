class_name GarageCharacter
extends Node3D
## المرحلة 2: الشخصية داخل الكراج — وضع Idle فقط، بنفس مجسم وسكنات وألوان صفحة البروفايل القديمة.
## بدون ملابس أو أي إضافات جديدة. يقرأ السكن واللون من PlayerProfile مثل الصفحة القديمة تماماً.

const PP = preload("res://ui/PlayerProfile.gd")
const MODEL_PATH := "res://assets/character/Y Bot.fbx"

## ارتفاع القدمين عن الأرضية (في الكراج الأرضية عند 0)
@export var foot_offset := 0.0

var _model: Node3D
var _shown_skin: StringName = &""


func _ready() -> void:
	add_to_group("profile_listeners") # تحديث لحظي عند تغيير السكن/اللون
	PP.load_profile()
	_spawn_model()


## يدير الشخصية لتواجه نقطة معيّنة (مثلاً الكاميرا)، وتتجاهل الارتفاع
func face_point(p: Vector3) -> void:
	var d := p - global_position
	d.y = 0.0
	if d.length() > 0.01:
		rotation.y = atan2(d.x, d.z)


func _on_profile_changed() -> void:
	refresh()


## يعيد بناء المجسم لو تغيّر السكن، وإلا يحدّث اللون فقط
func refresh() -> void:
	if not is_instance_valid(_model) or _shown_skin != PP.skin_id:
		_spawn_model()
	else:
		_apply_color()


func _spawn_model() -> void:
	var scene := ResourceTrace.load_res(MODEL_PATH) as PackedScene
	if scene == null:
		push_error("GarageCharacter: ما لقيت المجسم: " + MODEL_PATH)
		return
	if is_instance_valid(_model):
		remove_child(_model)
		_model.queue_free()
	_model = scene.instantiate() as Node3D
	_model.position.y = foot_offset
	# نفس حجم اللاعب داخل اللعبة (مقياس السكن × تصغير اللاعب) حتى يتطابق الشكل
	_model.scale = Vector3.ONE * CharacterSkin.scale_of(PP.skin_id) * CharacterPlayer.PLAYER_SIZE_MULT
	add_child(_model)
	CharacterSkin.apply(_find_skel(_model), PP.skin_id)
	_shown_skin = PP.skin_id
	_apply_color()
	_play_idle(_model)


func _apply_color() -> void:
	if not is_instance_valid(_model):
		return
	if CharacterSkin.tints_profile(PP.skin_id): # السكنات الأخرى بخاماتها الأصلية
		PP.apply_skin_to_model(_model, PP.get_color())


func _find_skel(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var r := _find_skel(c)
		if r != null:
			return r
	return null


func _play_idle(model: Node3D) -> void:
	var skel := _find_skel(model)
	if skel == null:
		return
	for n in model.find_children("*", "AnimationPlayer", true, false):
		(n as AnimationPlayer).stop()
	var anim: Animation = AnimationCatalog._load_clip(
		AnimationCatalog.FOLDER + "idle.fbx", model.get_path_to(skel), "idle")
	if anim == null:
		return
	anim.loop_mode = Animation.LOOP_LINEAR
	var lib := AnimationLibrary.new()
	lib.add_animation(&"idle", anim)
	var ap := AnimationPlayer.new()
	model.add_child(ap)
	ap.root_node = NodePath("..")
	ap.add_animation_library(&"", lib)
	ap.play(&"idle")
