extends "res://weapons/controller/WeaponProcess.gd"


# ───────────────────────────── الإطلاق والتلقيم ─────────────────────────────

# ───────────────────────────── لاعب بعيد (شبكة) ─────────────────────────────

## الحالة القادمة من جهاز صاحب اللاعب: هل السلاح بيده، هل يصوّب، هل يلقّم، وميل رأسه (لرفع/خفض السلاح).
func puppet_weapon(id: String) -> void:
	if WEAPON_IDS.has(id):
		_p_weapon = id


func puppet_sync(equipped_now: bool, aiming_now: bool, reloading_now: bool, pitch: float) -> void:
	_p_equipped = equipped_now
	_p_aim = aiming_now
	_p_pitch = pitch
	if reloading_now and not _reloading and equipped and (state == S.IDLE or state == S.FIRING):
		_reloading = true
		play_reload(false)
	elif not reloading_now and _reloading:
		_reloading = false
		if state == S.RELOADING:
			state = S.IDLE
			_play("Idle")


## طلقة من هذا اللاعب البعيد: وميض + أنميشن إطلاق + ارتداد الجسم (والصوت يشغّله LanNet حسب المسافة).
func puppet_fire() -> void:
	if not _is_puppet or not equipped or _ik == null:
		return
	_fire_t = 0.0
	_gun_kick = 1.0
	_kick_recoil()
	_flash_t = 0.085
	_flash_scale = randf_range(0.85, 1.2) * _flash_size()
	_flash_roll = 0.0 if (weapon_id == "sniper" or weapon_id == "akm") else randf() * TAU
	if _flash != null:
		_flash.call("fire", weapon_id, 0.06)
	if state == S.IDLE or state == S.FIRING:
		state = S.FIRING
		_play("Fire")


func _puppet_tick(delta: float) -> void:
	if _p_equipped and _p_weapon != weapon_id:
		_select_weapon(_p_weapon)
	if _p_equipped != equipped:
		if _p_equipped:
			equip()
		else:
			unequip()
	var dead := (bool(player.get("_dead")) or bool(player.get("_knocked")))
	var show := state != S.HIDDEN and not dead
	_aiming = _p_aim and show
	_hit_flash = 0.0
	_gun_kick = move_toward(_gun_kick, 0.0, delta * 9.0)
	if _rig != null:
		_rig.visible = show
	if _ik != null:
		_ik.weight = move_toward(_ik.weight, 1.0 if show else 0.0, delta * (6.0 if show else 24.0))
		_ik.active = _ik.weight > 0.001
		if _ik.active:
			_aim_t = move_toward(_aim_t, 1.0 if _aiming else 0.0, delta / float(AIM_TIME.get(weapon_id, AIM_TRANSITION)))
			var e := smoothstep(0.0, 1.0, _aim_t)
			var vr := player.get("visual_root") as Node3D
			var body := 0.0
			if vr != null:
				body = vr.global_rotation.y - deg_to_rad(float(player.get("model_yaw_degrees")))
			_aim_yaw = lerp_angle(_aim_yaw, body, 1.0 - exp(-20.0 * delta))
			var want_p := lerpf(LOW_READY_PITCH, clampf(_p_pitch, AIM_PITCH_DOWN, AIM_PITCH_UP), e)
			_aim_pitch = lerpf(_aim_pitch, want_p, 1.0 - exp(-24.0 * delta))
			_ik.aim_basis = Basis.from_euler(Vector3(_aim_pitch, _aim_yaw, 0.0))
			var t: Dictionary = tune["tp"]
			var rest := 1.0 - e
			var kick := _gun_kick * _gun_kick
			_ik.aim_blend = e
			_ik.hold_live = Vector2(player.velocity.x, player.velocity.z).length() < 0.4
			_ik.steady = bool(player.get("limping"))
			_ik.pos_offset = _wpos(t, _p_weapon) + _low_pos.lerp(_aim_pos, e) + Vector3(0.0, 0.0, GUN_KICK_BACK) * kick
			var rot := Basis.from_euler(Vector3(deg_to_rad(t["rot"].x), deg_to_rad(t["rot"].y), deg_to_rad(t["rot"].z)))
			rot = rot * Basis(Vector3.UP, deg_to_rad(_rest_yaw) * rest) * Basis(Vector3(0.0, 0.0, 1.0), deg_to_rad(_rest_roll) * rest)
			rot = rot * Basis.from_euler(Vector3(deg_to_rad(-GUN_KICK_UP) * kick, 0.0, 0.0))
			_ik.rot_offset = rot
			_ik.scale_mul = float(t["scale"]) * lerpf(1.0, 1.0 if (_p_weapon == "rpg" or _p_weapon == "sniper" or _p_weapon == "shotgun" or _p_weapon == "uzi" or _p_weapon == "akm") else AIM_SCALE_MUL, e) * _wscale(_p_weapon)
	if _flash != null:
		if _flash_t > 0.0 and _ik != null and show:
			_flash_t -= delta
			if not _flash.visible:
				_flash.global_transform = _ik.muzzle_xf(_flash_roll, _flash_scale)
			_flash.visible = true
			_ik.flash_roll = _flash_roll
			_ik.flash_scale = _flash_scale * (0.55 + 0.45 * clampf(_flash_t / 0.085, 0.0, 1.0))
		else:
			_flash.visible = false
	_update_overlay(delta, show)
