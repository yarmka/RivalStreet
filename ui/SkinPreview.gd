extends SubViewportContainer
## A real 3D thumbnail of one character skin (used for the skin icons of the profile page): the same model, skin, scale and idle
## animation the player has in the game, drawn live in its own tiny world with a transparent background.
##   skin_id   = which skin (ybot / swat / ch18 / ch08 / ch15, see CharacterSkin.SKINS)
##   tint      = colour of the Y Bot body (only skins that tint with the profile colour use it)
##   live      = true: animated + turning slowly (the selected skin). false: posed once, drawn once, then it costs nothing.
## Set skin_id / tint / delay_frames BEFORE add_child. delay_frames spreads the building of several previews over several frames
## (each one loads and rigs a character, so building all at once would freeze the page for a moment).
## Emits `failed` when the model could not be built (the owner then falls back to the flat picture).

const PP = preload("res://ui/PlayerProfile.gd")
const MODEL_PATH := "res://assets/character/Y Bot.fbx"
const FOV := 24.0
const CAM_DIST := 5.0           # m from the character
const LOOK_Y := 0.95            # m: the height the camera looks at (middle of the body)
const BASE_YAW := 0.45          # rad: slight three-quarter view when posed
const SPIN_SPEED := 0.9         # rad/s while live
const SETTLE_FRAMES := 8        # frames the pose needs (animation + retarget) before the picture is taken

signal failed

var skin_id: StringName = &"ybot"
var tint: Color = Color(0.3, 0.7, 0.95)
var delay_frames: int = 0
var live: bool = false:
	set(v):
		live = v
		_sync_mode()

static var _idle_anim: Animation
static var _idle_path: NodePath

var _vp: SubViewport
var _holder: Node3D
var _model: Node3D
var _ready_model := false
var _settle := 0


func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.transparent_bg = true
	_vp.msaa_3d = Viewport.MSAA_DISABLED
	_vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_vp)

	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.78, 0.84, 0.95)
	env.ambient_light_energy = 0.75
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var cam := Camera3D.new()
	cam.environment = env
	cam.fov = FOV
	cam.near = 0.1
	cam.far = 30.0
	_vp.add_child(cam)
	cam.position = Vector3(0.0, LOOK_Y, CAM_DIST)   # the character looks towards +Z, so the camera stands in front of him
	cam.current = true
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38.0, 22.0, 0.0)
	sun.light_energy = 1.15
	sun.shadow_enabled = false
	_vp.add_child(sun)
	_holder = Node3D.new()
	_holder.rotation.y = BASE_YAW
	_vp.add_child(_holder)

	for i in delay_frames:
		if not is_inside_tree():
			return
		await get_tree().process_frame
	_build_model()


func _process(delta: float) -> void:
	if not _ready_model:
		return
	if live:
		_holder.rotation.y = wrapf(_holder.rotation.y + delta * SPIN_SPEED, -PI, PI)
		return
	# not live: let the pose settle for a few frames, draw it once, then freeze the whole little world
	_settle += 1
	if _settle == SETTLE_FRAMES:
		_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	elif _settle == SETTLE_FRAMES + 3:
		_holder.process_mode = Node.PROCESS_MODE_DISABLED
		set_process(false)


## Y Bot colour changed (only matters for skins that follow the profile colour).
func set_tint(c: Color) -> void:
	tint = c
	if _ready_model and CharacterSkin.tints_profile(skin_id):
		PP.apply_skin_to_model(_model, tint)
		_redraw_once()


func _redraw_once() -> void:
	if live or _vp == null:
		return
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE


func _sync_mode() -> void:
	if _vp == null or not _ready_model:
		return
	if live:
		_holder.process_mode = Node.PROCESS_MODE_INHERIT
		_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
		set_process(true)
	else:
		# go back to the three-quarter pose and freeze again
		_holder.rotation.y = BASE_YAW
		_holder.process_mode = Node.PROCESS_MODE_INHERIT
		_settle = 0
		_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		set_process(true)


func _build_model() -> void:
	var scene := ResourceTrace.load_res(MODEL_PATH) as PackedScene
	if scene == null:
		failed.emit()
		return
	_model = scene.instantiate() as Node3D
	if _model == null:
		failed.emit()
		return
	# same size as the player inside the game (skin scale x player shrink)
	_model.scale = Vector3.ONE * CharacterSkin.scale_of(skin_id) * CharacterPlayer.PLAYER_SIZE_MULT
	_holder.add_child(_model)
	var skel := _find_skel(_model)
	if skel == null:
		failed.emit()
		return
	CharacterSkin.apply(skel, skin_id)
	if CharacterSkin.tints_profile(skin_id):
		PP.apply_skin_to_model(_model, tint)
	_play_idle(_model, skel)
	_ready_model = true
	_settle = 0
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if not live else SubViewport.UPDATE_WHEN_VISIBLE
	set_process(true)


func _find_skel(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n as Skeleton3D
	for c in n.get_children():
		var r := _find_skel(c)
		if r != null:
			return r
	return null


func _play_idle(model: Node3D, skel: Skeleton3D) -> void:
	for n in model.find_children("*", "AnimationPlayer", true, false):
		(n as AnimationPlayer).stop()
	var sp: NodePath = model.get_path_to(skel)
	if _idle_anim == null or _idle_path != sp:
		var a: Animation = AnimationCatalog._load_clip(AnimationCatalog.FOLDER + "idle.fbx", sp, "idle")
		if a == null:
			return
		a.loop_mode = Animation.LOOP_LINEAR
		_idle_anim = a
		_idle_path = sp
	var lib := AnimationLibrary.new()
	lib.add_animation(&"idle", _idle_anim)
	var ap := AnimationPlayer.new()
	model.add_child(ap)
	ap.root_node = NodePath("..")
	ap.add_animation_library(&"", lib)
	ap.play(&"idle")
