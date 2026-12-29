extends Node3D
## مشهد معاينة أنميشن الركوب (شغّل هذا المشهد وحده). سحب = دوران الكاميرا، والشريط = تنقل لقطة لقطة.

const SKIN: StringName = &"ch15"

var seq: MotoMountSequence
var t := 0.0
var playing := true
var speed := 1.0
var yaw := 1.95
var pitch := 0.16
var dist := 3.4
var auto_cam := true          # كاميرا تلقائية تلف للجهة المهمة؛ تتوقف عند السحب، و"إعادة" ترجعها
## [الزمن، زاوية الكاميرا]
const CAM_KEYS := [[0.0, 2.15], [2.6, 1.95], [4.4, 1.75], [5.0, 2.55], [6.0, 2.4], [7.0, 1.2], [9.0, 0.75], [10.9, 0.55],
	[11.6, -1.2], [14.6, -1.25], [15.3, -0.35], [16.6, 0.3], [17.0, 1.35], [18.0, 1.35], [19.0, 0.9], [21.5, 0.75]]
var ducati := false
var dismount := false
## كاميرا النزول
const DIS_CAM := [[0.0, 0.9], [2.4, 0.8], [3.5, -0.3], [4.0, 1.2], [5.6, 0.9], [6.5, 2.4], [8.2, 2.5], [9.4, 1.7], [11.0, 0.5], [13.5, 0.4]]
var _rig: MotoRig
var _rider: Node3D
var cam: Camera3D
var _slider: HSlider
var _label: Label
var _play: Button


func _ready() -> void:
	_build_world()
	_build_bike()
	_build_ui()
	seq.apply(0.0)


func _build_bike() -> void:
	if _rig:
		_rig.free()
		_rider.free()
	var rig := MotoRig.new()
	rig.ducati = ducati
	_rig = rig
	add_child(rig)
	var rider := Node3D.new()
	add_child(rider)
	_rider = rider
	var model: Node3D = (load("res://assets/character/Y Bot.fbx") as PackedScene).instantiate()
	rider.add_child(model)
	for ap in model.find_children("*", "AnimationPlayer", true, false):
		ap.queue_free()
	var skel: Skeleton3D = model.find_children("*", "Skeleton3D", true, false)[0]
	CharacterSkin.apply(skel, SKIN)
	var fix: RiderSkinFix = null
	for c in model.find_children("*", "SkeletonModifier3D", true, false):
		if c is SwatRetarget:
			fix = RiderSkinFix.new()
			fix.source = skel
			c.get_parent().add_child(fix)      # بعد SwatRetarget
	var walk_scene: Node = (load("res://assets/animations/walk.fbx") as PackedScene).instantiate()
	var ap := walk_scene.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	var walk: Animation = ap.get_animation(ap.get_animation_list()[0])
	walk_scene.free()
	seq = MotoDismountSequence.new(rig, rider, skel, walk) if dismount else MotoMountSequence.new(rig, rider, skel, walk)
	seq.skin_fix = fix


func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.55, 0.62, 0.7)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.8, 0.82, 0.86)
	e.ambient_light_energy = 0.75
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, 35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 25.0
	add_child(sun)
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(60, 60)
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.26, 0.27, 0.29)
	plane.material = m
	floor_mesh.mesh = plane
	add_child(floor_mesh)
	for i in range(-8, 30):
		var line := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.1, 0.004, 0.5)
		line.mesh = box
		line.position = Vector3(1.9, 0.002, i)
		add_child(line)
	cam = Camera3D.new()
	cam.fov = 42.0
	add_child(cam)


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE, Control.PRESET_MODE_MINSIZE, 24)
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	layer.add_child(box)
	_label = Label.new()
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_label)
	_slider = HSlider.new()
	_slider.max_value = seq.length()
	_slider.step = 1.0 / 30.0
	_slider.custom_minimum_size.y = 48
	_slider.value_changed.connect(func(v: float) -> void:
		playing = false
		_play.text = "تشغيل"
		t = v)
	box.add_child(_slider)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(row)
	_play = _button(row, "إيقاف", func() -> void:
		playing = not playing
		_play.text = "إيقاف" if playing else "تشغيل")
	_button(row, "إعادة", func() -> void:
		t = 0.0
		seq.go_at = -1.0
		playing = true
		auto_cam = true
		_play.text = "إيقاف")
	_button(row, "بنزين", func() -> void:
		if seq.press_throttle(t):
			playing = true
			_play.text = "إيقاف")
	var bike := _button(row, "دوكاتي", Callable())
	bike.pressed.connect(func() -> void:
		ducati = not ducati
		bike.text = "هوندا" if ducati else "دوكاتي"
		_build_bike()
		t = 0.0
		playing = true)
	_button(row, "◀ لقطة", func() -> void: _step(-1))
	_button(row, "لقطة ▶", func() -> void: _step(1))
	var slow := _button(row, "1x", Callable())
	slow.pressed.connect(func() -> void:
		speed = {1.0: 0.5, 0.5: 0.25, 0.25: 1.0}[speed]
		slow.text = "%sx" % speed)


func _button(row: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(96, 56)
	if cb.is_valid():
		b.pressed.connect(cb)
	row.add_child(b)
	return b


func _step(d: int) -> void:
	playing = false
	_play.text = "تشغيل"
	t = clampf(t + d / 30.0, 0.0, seq.length())


func _unhandled_input(ev: InputEvent) -> void:
	if ev is InputEventScreenDrag or (ev is InputEventMouseMotion and ev.button_mask & MOUSE_BUTTON_MASK_LEFT):
		auto_cam = false
		yaw -= ev.relative.x * 0.006
		pitch = clampf(pitch + ev.relative.y * 0.004, -0.05, 1.2)


func _process(delta: float) -> void:
	if playing:
		t += delta * speed * (MotoDismountSequence.DIS_RATE if dismount else MotoMountSequence.RATE)
		if t > seq.length() + 1.0:
			t = 0.0
			seq.go_at = -1.0
	show_time(minf(t, seq.length()))


func show_time(at: float) -> void:
	seq.apply(at)
	_slider.max_value = seq.length()
	_slider.set_value_no_signal(at)
	var elapsed := at
	at = seq.timeline(elapsed)
	var cams: Array = DIS_CAM if dismount else CAM_KEYS
	if auto_cam:
		for i in cams.size() - 1:
			if at >= cams[i][0] and at <= cams[i + 1][0]:
				var target := lerpf(cams[i][1], cams[i + 1][1], smoothstep(cams[i][0], cams[i + 1][0], at))
				yaw = target if elapsed <= 0.05 else lerpf(yaw, target, 0.1)   # بدون قفزة عند تخطي مقطع
				break
	var phase := ""
	for ph in (MotoDismountSequence.DIS_PHASES if dismount else MotoMountSequence.PHASES):
		if at >= ph[0]:
			phase = ph[1]
	if ducati and not dismount and at >= 11.0 and at < 16.8:
		phase = "تشغيل المحرك بالزر"
	_label.text = "%s  —  %.2f ث (لقطة %d)" % [phase, elapsed, int(elapsed * 30.0)]
	var focus: Vector3 = seq.rider.transform * seq.pose.bone_pos("Hips")
	var bike_w := 0.65 * (1.0 - smoothstep(10.6, 12.0, at)) if dismount else lerpf(0.2, 0.65, smoothstep(0.8, 2.8, at))
	focus = focus.lerp(seq.rig.position + Vector3(0.1, 0.9, -0.05), bike_w)
	focus.y = 0.85
	cam.position = focus + Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * dist
	cam.look_at(focus)
