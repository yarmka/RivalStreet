extends "res://weapons/controller/WeaponApi.gd"


func _ready() -> void:
	player = get_parent() as CharacterBody3D
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load_tune()
	# Beretta GLB is read in a background thread from the start, so the first time it is selected there is no load hitch.
	if ResourceLoader.exists(BERETTA_PATH):
		ResourceTrace.threaded_request(BERETTA_PATH)
	_is_puppet = bool(player.get("is_puppet"))
	if _is_puppet:
		_build()
		_flash = BulletFx.make_muzzle_flash()
		add_child(_flash)
		if _ik != null:
			_ik.flash = _flash
		return
	add_to_group("touch_blockers")
	var hl := CanvasLayer.new()
	hl.layer = 11
	add_child(hl)
	_hud = Control.new()
	_hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.draw.connect(_draw_hud)
	hl.add_child(_hud)
	_scope = ScopeFx.new()
	add_child(_scope)
	_build()
	_flash = BulletFx.make_muzzle_flash()
	add_child(_flash)
	if _ik != null:
		_ik.flash = _flash
	WeaponSfx.warm_up.call_deferred()
	# تحميل مقاطع البندقية مسبقاً بعد بدء اللعبة حتى لا يحصل هبوط FPS عند أول تبديل سلاح
	get_tree().create_timer(2.0).timeout.connect(func():
		if not equipped:
			_set_rifle(true)
			_set_rifle(false))


# ───────────────────────────── البناء ─────────────────────────────

func _build() -> void:
	var skel := player.get("_target_skeleton") as Skeleton3D
	if skel == null:
		push_warning("WeaponController: لا يوجد Skeleton للاعب")
		return
	_rig = Node3D.new()
	_rig.name = "WeaponRig"
	_rig.top_level = true
	_rig.visible = false
	add_child(_rig)
	var inst: Node3D = (MODEL.instantiate() as Node3D) if MODEL != null else Node3D.new()
	_rig.add_child(inst)
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 16.0 # الميش مسكّن بوحدات سم
	for n in inst.find_children("Mag2*", "Node3D", true, false):
		(n as Node3D).visible = false # المخزن الاحتياطي الثابت: كان يظهر طائراً خلف اللاعب
	for n in inst.find_children("*", "AnimationPlayer", true, false):
		_ap = n as AnimationPlayer
	var gun_skel: Skeleton3D = null
	for n in inst.find_children("*", "Skeleton3D", true, false):
		gun_skel = n as Skeleton3D
	_m4_inst = inst
	_fade_near_camera(inst)
	_m4_ap = _ap
	if _ap != null:
		_prep_anims(_ap)
		_ap.animation_finished.connect(_on_anim_finished)
	_ik = WeaponArmIK.new()
	_ik.name = "WeaponArmIK"
	_ik.gun_skel = gun_skel
	_ik.rig = _rig
	_ik.body = player
	if gun_skel != null:
		for bi in gun_skel.get_bone_count():
			if gun_skel.get_bone_name(bi).begins_with("Main_j"):
				_ik.main_bone = bi
				break
		if _ik.main_bone < 0:
			push_warning("WeaponController: عظمة Main_j غير موجودة في موديل السلاح — الفوهة ستكون تقريبية")
	_m4_skel = _ik.gun_skel
	_m4_main = _ik.main_bone
	_ik.active = false
	skel.add_child(_ik) # بعد HeadLook ليأخذ الذراعان الأولوية
	var still: SkeletonModifier3D = (load("res://player/movement/UpperStillModifier.gd") as GDScript).new()
	still.name = "UpperStill"
	still.set("player", player)
	skel.add_child(still)
	skel.move_child(still, _ik.get_index())   # before the arm IK: the weapon is placed on the calm torso
	_ov = PoseOverlay.new()
	_ov.name = "PoseOverlay"
	skel.add_child(_ov)
	var hl := player.get("_head_look") as Node
	if hl != null:
		skel.move_child(_ov, hl.get_index()) # قبل HeadLook: الميلان/الالتفات فوقه


func _prep_anims(ap: AnimationPlayer) -> void:
	var lib := ap.get_animation_library(&"")
	if lib == null:
		return
	for nm in ANIMS:
		if not lib.has_animation(nm):
			continue
		var a: Animation = lib.get_animation(nm)
		if a.has_meta("trimmed"):
			continue
		var t0 := INF
		var t1 := 0.0
		for i in a.get_track_count():
			for k in a.track_get_key_count(i):
				var kt := a.track_get_key_time(i, k)
				t0 = minf(t0, kt)
				t1 = maxf(t1, kt)
		if t0 == INF:
			continue
		for i in a.get_track_count():
			for k in a.track_get_key_count(i):
				a.track_set_key_time(i, k, a.track_get_key_time(i, k) - t0)
		a.length = t1 - t0
		a.loop_mode = Animation.LOOP_NONE
		a.set_meta("trimmed", true)
	if lib.has_animation("Draw") and not lib.has_animation("Idle"):
		var d: Animation = lib.get_animation("Draw")
		var idle := Animation.new()
		idle.length = 1.0
		idle.loop_mode = Animation.LOOP_LINEAR
		for i in d.get_track_count():
			var n := d.track_get_key_count(i)
			if n == 0:
				continue
			var ti := idle.add_track(d.track_get_type(i))
			idle.track_set_path(ti, d.track_get_path(i))
			var v = d.track_get_key_value(i, n - 1)
			idle.track_insert_key(ti, 0.0, v)
			idle.track_insert_key(ti, 1.0, v)
		lib.add_animation("Idle", idle)
	ap.playback_default_blend_time = 0.12
	ap.set_blend_time("Fire", "Idle", 0.05)
	ap.set_blend_time("Idle", "Fire", 0.02)
	ap.set_blend_time("Fire", "Fire", 0.0)


# ───────────────────────────── الحالات والأنميشن ─────────────────────────────

func _play(anim: String, speed := 1.0) -> void:
	if _ap != null and _ap.has_animation(anim):
		if anim == "Idle" and _ap == _pistol_ap:
			# The Beretta GLB's "Idle" clip is a short slide-back move that ENDS with the slide racked open (looked like a rack pose
			# while ready). The ready pose is its first frame (slide closed), so show that frame and hold it.
			_ap.play(anim, -1.0, 1.0)
			_ap.seek(0.0, true)
			_ap.pause()
			return
		_ap.play(anim, -1.0, speed)


func _on_anim_finished(anim: StringName) -> void:
	if weapon_id == "pistol" and _reloading and String(anim) == "Reload_Empty":
		return   # the Beretta continues with Rack (timer in reload()), the reload is not over yet
	match String(anim):
		"Draw", "Reload", "Reload_Empty", "Fire", "Rack":
			if String(anim).begins_with("Reload") or String(anim) == "Rack":
				_finish_reload()
			if equipped:
				state = S.IDLE
				_play("Idle")
		"Holster":
			state = S.HIDDEN
			equipped = false
			_set_rifle(false)
