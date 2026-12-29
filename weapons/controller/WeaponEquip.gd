extends "res://weapons/controller/WeaponSetup.gd"


## يبدّل الموديل/المسكة بين M4 و RPG و السنايبر و البيريتا (كلها عدا M4 تُنشأ عند أول استعمال).
func _select_weapon(id: String) -> void:
	weapon_id = id
	var rpg := id == "rpg"
	var snp := id == "sniper"
	var pis := id == "pistol"
	var sgn := id == "shotgun"
	var uzn := id == "uzi"
	var akn := id == "akm"
	var grip := rpg or snp or sgn or uzn or akn
	can_fire = true
	_rpg_reload_id += 1
	_reload_id += 1
	if pis:
		_low_pos = PistolGrip.LOW_READY_POS
		_aim_pos = PistolGrip.AIM_POS
		_rest_roll = PistolGrip.REST_ROLL_DEG
		_rest_yaw = PistolGrip.REST_YAW_DEG
	elif akn:
		_low_pos = AkmGrip.LOW_READY_POS
		_aim_pos = AkmGrip.AIM_POS
		_rest_roll = AkmGrip.REST_ROLL_DEG
		_rest_yaw = AkmGrip.REST_YAW_DEG
	elif uzn:
		_low_pos = UziGrip.LOW_READY_POS
		_aim_pos = UziGrip.AIM_POS
		_rest_roll = UziGrip.REST_ROLL_DEG
		_rest_yaw = UziGrip.REST_YAW_DEG
	elif sgn:
		_low_pos = ShotgunGrip.LOW_READY_POS
		_aim_pos = ShotgunGrip.AIM_POS
		_rest_roll = ShotgunGrip.REST_ROLL_DEG
		_rest_yaw = ShotgunGrip.REST_YAW_DEG
	elif snp:
		_low_pos = SniperGrip.LOW_READY_POS
		_aim_pos = SniperGrip.AIM_POS
		_rest_roll = SniperGrip.REST_ROLL_DEG
		_rest_yaw = SniperGrip.REST_YAW_DEG
	else:
		_low_pos = RpgGrip.LOW_READY_POS if rpg else LOW_READY_POS
		_aim_pos = RpgGrip.AIM_POS if rpg else AIM_POS
		_rest_roll = RpgGrip.REST_ROLL_DEG if rpg else REST_ROLL_DEG
		_rest_yaw = RpgGrip.REST_YAW_DEG if rpg else REST_YAW_DEG
	if _ik == null or _rig == null:
		return
	_ik.muzzle_local = Vector3.INF
	_ik.muzzle_follow = null
	if _m4_inst != null:
		_m4_inst.visible = not (grip or pis)
	if _rpg_inst != null:
		_rpg_inst.visible = rpg
	if _sniper_inst != null:
		_sniper_inst.visible = snp
	if _shotgun_inst != null:
		_shotgun_inst.visible = sgn
	if _uzi_inst != null:
		_uzi_inst.visible = uzn
	if _akm_inst != null:
		_akm_inst.visible = akn
	if _pistol_inst != null:
		_pistol_inst.visible = pis
	if rpg:
		if _rpg_inst == null:
			_rpg_inst = (RPG_MODEL.instantiate() as Node3D) if RPG_MODEL != null else Node3D.new()
			_fade_near_camera(_rpg_inst)
			_rig.add_child(_rpg_inst)
			for n in _rpg_inst.find_children("*", "MeshInstance3D", true, false):
				var mi := n as MeshInstance3D
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_rpg_inst.visible = true
		if _rpg_rocket_node == null:
			_rpg_rocket_node = _rpg_inst.find_child("rocket", true, false) as Node3D
		if _rpg_rocket_node != null:
			_rpg_rocket_node.visible = _is_puppet or int(WeaponDB.ammo("rpg")[0]) > 0
		if _m4_ap != null:
			_m4_ap.stop()
		_ap = null
		RpgGrip.apply(_ik)
	elif akn:
		if _akm_inst == null:
			var aps := ResourceTrace.load_res(AKM_PATH) as PackedScene
			if aps == null:
				push_warning("WeaponController: akm.glb لم يُحمَّل — ارفع الملف على ريبو الأصول (assets/weapons/akm.glb) وافتح المشروع في Godot ليُستورد")
				_m4_inst.visible = true
				_ap = _m4_ap
				_ik.grip_mode = false
				return
			var araw := aps.instantiate() as Node3D
			_akm_inst = AkmGrip.wrap(araw)
			_fade_near_camera(_akm_inst)
			_rig.add_child(_akm_inst)
			for n in araw.find_children("*", "MeshInstance3D", true, false):
				var ami := n as MeshInstance3D
				ami.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				ami.extra_cull_margin = 4.0
		_akm_inst.visible = true
		if _m4_ap != null:
			_m4_ap.stop()
		_ap = null
		AkmGrip.apply(_ik)
	elif uzn:
		if _uzi_inst == null:
			var ups := ResourceTrace.load_res(UZI_PATH) as PackedScene
			if ups == null:
				push_warning("WeaponController: uzi.glb لم يُحمَّل — ارفع الملف على ريبو الأصول وافتح المشروع في Godot ليُستورد")
				_m4_inst.visible = true
				_ap = _m4_ap
				_ik.grip_mode = false
				return
			var uraw := ups.instantiate() as Node3D
			_uzi_inst = UziGrip.wrap(uraw)
			_fade_near_camera(_uzi_inst)
			_rig.add_child(_uzi_inst)
			for n in uraw.find_children("*", "MeshInstance3D", true, false):
				var umi := n as MeshInstance3D
				umi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				umi.extra_cull_margin = 4.0
		_uzi_inst.visible = true
		if _m4_ap != null:
			_m4_ap.stop()
		_ap = null
		UziGrip.apply(_ik)
	elif sgn:
		if _shotgun_inst == null:
			var sps := ResourceTrace.load_res(SHOTGUN_PATH) as PackedScene
			if sps == null:
				push_warning("WeaponController: benelli_m4.glb لم يُحمَّل — ارفع الملف على ريبو الأصول وافتح المشروع في Godot ليُستورد")
				_m4_inst.visible = true
				_ap = _m4_ap
				_ik.grip_mode = false
				return
			var sraw := sps.instantiate() as Node3D
			_shotgun_inst = ShotgunGrip.wrap(sraw)
			_fade_near_camera(_shotgun_inst)
			_rig.add_child(_shotgun_inst)
			for n in sraw.find_children("*", "MeshInstance3D", true, false):
				var smi := n as MeshInstance3D
				smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				smi.extra_cull_margin = 16.0
		_shotgun_inst.visible = true
		if _m4_ap != null:
			_m4_ap.stop()
		_ap = null
		ShotgunGrip.apply(_ik)
	elif snp:
		if _sniper_inst == null:
			var raw: Node3D = (SNIPER_MODEL.instantiate() as Node3D) if SNIPER_MODEL != null else Node3D.new()
			_sniper_inst = SniperGrip.wrap(raw)
			_fade_near_camera(_sniper_inst)
			_rig.add_child(_sniper_inst)
			for n in raw.find_children("*", "MeshInstance3D", true, false):
				var mi := n as MeshInstance3D
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mi.extra_cull_margin = 16.0
		_sniper_inst.visible = true
		if _m4_ap != null:
			_m4_ap.stop()
		_ap = null
		SniperGrip.apply(_ik)
	elif pis:
		if _pistol_inst == null:
			var ps := ResourceTrace.load_res(BERETTA_PATH) as PackedScene
			if ps == null:
				push_warning("WeaponController: beretta.glb لم يُحمَّل — افتح المشروع في Godot ليُستورد الملف")
				_m4_inst.visible = true
				_ap = _m4_ap
				_ik.grip_mode = false
				return
			_pistol_inst = ps.instantiate() as Node3D
			_fade_near_camera(_pistol_inst)
			_rig.add_child(_pistol_inst)
			for n in _pistol_inst.find_children("*", "MeshInstance3D", true, false):
				var mi := n as MeshInstance3D
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mi.extra_cull_margin = 16.0
			for n in _pistol_inst.find_children("*", "AnimationPlayer", true, false):
				_pistol_ap = n as AnimationPlayer
			for n in _pistol_inst.find_children("*", "Skeleton3D", true, false):
				_pistol_skel = n as Skeleton3D
			if _pistol_skel != null:
				for bi in _pistol_skel.get_bone_count():
					if _pistol_skel.get_bone_name(bi).begins_with("Main_j"):
						_pistol_main = bi
						break
			if _pistol_ap != null:
				_prep_anims(_pistol_ap)
				_pistol_ap.animation_finished.connect(_on_anim_finished)
			_pistol_slide = _pistol_inst.find_child("slide", true, false) as Node3D
			if _pistol_slide != null and _pistol_slide.is_inside_tree():
				_pistol_slide_rest = _rig.global_transform.affine_inverse() * _pistol_slide.global_position   # still in its rest pose here (no animation has played yet)
		_pistol_inst.visible = true
		if _m4_ap != null:
			_m4_ap.stop()
		_ap = _pistol_ap
		PistolGrip.apply(_ik)
		_ik.muzzle_follow = _pistol_slide
		_ik.muzzle_follow_rest = _pistol_slide_rest
		_ik.gun_skel = _pistol_skel
		_ik.main_bone = _pistol_main
		_ik._ready_ids = false
	else:
		_ap = _m4_ap
		_ik.grip_mode = false
		if _ik.gun_skel != _m4_skel:
			_ik.gun_skel = _m4_skel
			_ik.main_bone = _m4_main
			_ik._ready_ids = false
	_ik.flash = null if rpg else _flash
	_ik._rest_have_slots.fill(false)   # the carried pose is re-derived from the animated hand for the new weapon
	_aiming = false
	_fire_held = false
	_reloading = false
	_nv = false


func equip() -> void:
	if not _is_puppet and false:
		return   # inside a mining cave: the weapon stays away
	var owner_body: Node = get_parent()
	if owner_body != null and owner_body.get("swimming") == true:
		return   # swimming: the weapon stays holstered (SwimController puts it back after the swim)
	equipped = true
	if not _is_puppet and is_inside_tree():
		WeaponSfx.net(self, "equip", -4.0)
	_reloading = false
	_set_rifle(true)
	# بدون أنميشن Draw (كان يستغرق ثانية والسلاح منخفض ولا يمكن التصويب): السلاح جاهز فوراً ويرتفع تلقائياً.
	state = S.IDLE
	_play("Idle")
	_aim_t = 0.0
	_aim_pitch = LOW_READY_PITCH - 0.5
	_sync_ammo()


## Switching to another weapon / fists: the rifle disappears at once (no Holster clip that keeps it on screen).
func unequip() -> void:
	if not equipped:
		return
	if _ap != null:
		_ap.stop()
	state = S.HIDDEN
	equipped = false
	_reloading = false
	_aiming = false
	_fire_held = false
	_touches.clear()
	_set_rifle(false)


func play_fire() -> void:
	if state == S.IDLE or state == S.FIRING:
		state = S.FIRING
		_fire_t = 0.0
		_play("Fire")


func play_reload(empty := false) -> void:
	if state == S.IDLE or state == S.FIRING:
		state = S.RELOADING
		_play("Reload_Empty" if empty else "Reload", RELOAD_SPEED)


## المنظور الأول: اتجاه الكاميرا. الثالث + تصويب: نحو النقطة المصوَّب عليها (والجسم يلتفّ إليها).
## الثالث بدون تصويب: السلاح يتبع الجسم تماماً (بلا انحراف) فلا يخترق الجسم.
## Weapon surfaces that get closer than ~12 cm to the camera dissolve (dither) instead of cutting through the lens.
func _fade_near_camera(root: Node) -> void:
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		for surf in mi.mesh.get_surface_count():
			var std := mi.get_active_material(surf) as StandardMaterial3D
			if std == null:
				continue
			var copy := std.duplicate() as StandardMaterial3D
			copy.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_DITHER
			copy.distance_fade_min_distance = 0.04
			copy.distance_fade_max_distance = 0.13
			mi.set_surface_override_material(surf, copy)


func _update_aim(fp_mode: bool, delta: float) -> void:
	var yc := float(player.get("_camera_yaw"))
	var pc := float(player.get("_pitch"))
	# 0..1 eased progress between low-ready and aiming: the rifle glides up (and back down) instead of snapping.
	_aim_t = move_toward(_aim_t, 1.0 if _aiming else 0.0, delta / float(AIM_TIME.get(weapon_id, AIM_TRANSITION)))
	var e := _smoother(_aim_t)
	if fp_mode:
		_aim_yaw = yc
		_aim_goal_p = clampf(pc, AIM_PITCH_DOWN, AIM_PITCH_UP)
	else:
		var vr := player.get("visual_root") as Node3D
		var body := yc
		if vr != null:
			body = vr.rotation.y - deg_to_rad(float(player.get("model_yaw_degrees")))
		if _aiming:
			var r := _aim_cast()
			var chest := player.global_position + Vector3.UP * 1.4
			var dir: Vector3 = r["dir"]
			if (r["target"] - chest).length() > 1.2:
				dir = (r["target"] - chest).normalized()
			# Steep upward / downward aim: the horizontal part of chest -> target is tiny and unstable (the camera sits behind
			# the shoulder), so the body used to whip round to the other side. Near vertical, trust the camera yaw instead,
			# and never let the body turn more than ~25 degrees away from where the camera looks.
			var horiz := Vector2(dir.x, dir.z).length()
			var hit_yaw := atan2(-dir.x, -dir.z)
			var steady := smoothstep(0.25, 0.7, horiz)
			_aim_goal_y = lerp_angle(yc, hit_yaw, steady)
			_aim_goal_y = yc + clampf(angle_difference(yc, _aim_goal_y), -0.45, 0.45)
			_aim_goal_p = clampf(asin(clampf(dir.y, -1.0, 1.0)), AIM_PITCH_DOWN, AIM_PITCH_UP)
			player.set("aim_override_yaw", _aim_goal_y)
			player.set("aim_override_t", 0.25)
		elif _aim_t <= 0.0:
			_aim_goal_y = body
		_aim_yaw = lerp_angle(_aim_yaw, lerp_angle(body, _aim_goal_y, e), 1.0 - exp(-lerpf(14.0, 30.0, e) * delta))
		# السلاح لا يلتف أكثر من ~46° عن اتجاه الجسم (شكلي فقط؛ الرصاص يعتمد على الكاميرا): يمنع اختراق الرأس/الكتف أثناء الجري والدوران.
		_aim_yaw = body + clampf(angle_difference(body, _aim_yaw), -GUN_MAX_YAW_FROM_BODY, GUN_MAX_YAW_FROM_BODY)
	var want_p := lerpf(LOW_READY_PITCH, _aim_goal_p, e)
	_aim_pitch = lerpf(_aim_pitch, want_p, 1.0 - exp(-24.0 * delta))
	_ik.aim_basis = Basis.from_euler(Vector3(_aim_pitch, _aim_yaw, 0.0))
