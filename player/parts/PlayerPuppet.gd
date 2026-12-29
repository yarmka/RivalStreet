extends "res://player/parts/PlayerApi.gd"


func _puppet_ready() -> void:
	add_to_group("remote_player")
	collision_layer = 0
	collision_mask = 0
	collision_shape.disabled = true
	set_physics_process(false)
	set_process(false)
	set_process_unhandled_input(false)
	visual_root.scale = _visual_scale()
	visual_root.position.y = model_y_offset
	camera.current = false
	_setup_animation_player()
	_cache_animation_names()
	_setup_animation_tree()
	_setup_first_person_fade()
	for m in _fp_materials:
		m.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_DISABLED
	_apply_profile_skin()
	var hb := HitBox.new() # bullets from other players hit these zones (head / chest / abdomen / arms / legs)
	hb.name = "HitBox"
	hb.owner_player = self
	add_child(hb)
	_puppet_hitbox = hb
	# ragdoll for the remote body: when its owner dies it falls limp on every device
	if _target_skeleton != null:
		_ragdoll = RagdollController.new()
		_ragdoll.idle_detached = true   # no PhysicalBone3D in the physics world while alive (see RagdollController)
		_ragdoll.build(_target_skeleton)
	# movement modules of a remote body: only the body reaction works here (it plays what LanNet._react receives); the rest never runs
	_mv_hub = MovementHub.new()
	_mv_hub.setup(self)
	# the rifle in the hands of the remote player (lean mode: no HUD, no input; driven by puppet_apply)
	var wc: Node = preload("res://weapons/controller/WeaponController.gd").new()
	wc.name = "Weapons"
	add_child(wc)
	_puppet_weapons = wc


## [state, gait, strafe blend, ts locomotion, ts strafe, ts current state] — يُرسل للاعبين الآخرين.
func puppet_snapshot() -> Array:
	var cur := String(_last_state)
	var ts_cur = _anim_tree.get("parameters/%s/ts/scale" % cur) if cur != "" else null
	var ts_loc = _anim_tree.get("parameters/locomotion/ts/scale")
	var ts_str = _anim_tree.get("parameters/strafe/ts/scale")
	var wc: Node = get_node_or_null("Weapons")
	var w_eq: bool = wc != null and bool(wc.get("equipped"))
	var w_rl: bool = wc != null and bool(wc.get("_reloading"))
	return [cur, _anim_gait, _strafe_blend,
		float(ts_loc) if ts_loc != null else 1.0,
		float(ts_str) if ts_str != null else 1.0,
		float(ts_cur) if ts_cur != null else 1.0,
		snappedf(_pitch, 0.01), weapon_aim, w_eq, w_rl, String(wc.get("weapon_id")) if wc != null else "m4"]


func _puppet_anim_write() -> void:
	_anim_tree.set("parameters/locomotion/bs/blend_position", _pp_gait_c)
	if _has_idle_blend:
		_anim_tree.set("parameters/locomotion/mix/blend_amount", smoothstep(0.0, 0.95, _pp_gait_c))
	_anim_tree.set("parameters/strafe/bs/blend_position", _pp_strafe_c)


## Called every rendered frame by LanNet for a remote body: the walk / strafe blend glides to the last received value (no 20 Hz stepping).
func puppet_anim_tick(delta: float) -> void:
	# section 7: foot IK and turn inertia on the remote body too (computed here from its synced motion)
	if _mv_hub != null and not puppet_dead and puppet_fall_state == 0:
		var turn: Object = _mv_hub.get_module("turn_dynamics")
		if turn != null and turn.enabled and visual_root != null:
			turn.call("puppet_step", delta, visual_root.global_rotation.y, _pp_gait_c)
			turn.call("frame_step", delta)
		var ik: Object = _mv_hub.get_module("foot_ik")
		if ik != null and ik.enabled:
			ik.call("frame_step", delta)
	if not _pp_have or _anim_tree == null or not _anim_tree.active or puppet_dead or puppet_fall_state != 0:
		return
	var w: float = 1.0 - exp(-delta * 14.0)
	_pp_gait_c = lerpf(_pp_gait_c, _pp_gait_t, w)
	_pp_strafe_c = _pp_strafe_c.lerp(_pp_strafe_t, w)
	_puppet_anim_write()


func puppet_apply(a: Array) -> void:
	if _anim_tree == null or _anim_playback == null or a.size() < 6 or puppet_dead or puppet_fall_state != 0:
		return   # (knocked down / getting up: the ragdoll or the get-up clip owns the body)
	var st := StringName(a[0])
	var machine := _anim_tree.tree_root as AnimationNodeStateMachine
	if st != &"" and st != _last_state and machine != null and machine.has_node(st):
		_anim_tree.active = true
		_anim_playback.travel(st)
		_last_state = st
	# section 6: the blend values arrive ~20 times a second; they are only the TARGET, puppet_anim_tick() glides to them every frame
	_pp_gait_t = float(a[1])
	_pp_strafe_t = a[2] if a[2] is Vector2 else _pp_strafe_t
	if not _pp_have:
		_pp_have = true
		_pp_gait_c = _pp_gait_t
		_pp_strafe_c = _pp_strafe_t
	_puppet_anim_write()
	_set_time_scale(&"locomotion", float(a[3]))
	_set_time_scale(&"strafe", float(a[4]))
	if st in [&"sneak_walk", &"land", &"jump", &"run_jump", &"roll"] or SWIM_CLIP_STATES.has(String(st)) or IdleTurnData.is_state(st):   # idle_turn_*: the turn clip plays at the owner's speed
		_set_time_scale(st, float(a[5]))
	elif st == &"running_slide":   # 0 = the owner holds the slide pose on a slope (_set_time_scale cannot go to 0)
		_anim_tree.set("parameters/running_slide/ts/scale", clampf(float(a[5]), 0.0, 3.0))
	if a.size() >= 10:
		_pitch = float(a[6])
		weapon_aim = bool(a[7])
		if _puppet_weapons != null:
			if a.size() >= 11:
				_puppet_weapons.call("puppet_weapon", String(a[10]))
			_puppet_weapons.call("puppet_sync", bool(a[8]), bool(a[7]), bool(a[9]), float(a[6]))


## A remote player died on his own device: the body goes limp (ragdoll) here too, and can no longer be shot.
## The remote player's skin (Y Bot / SWAT / Cyberpunk) comes with his state: everybody sees the skin he really chose.
func puppet_set_skin(id: StringName) -> void:
	if not is_puppet or _target_skeleton == null:
		return
	id = CharacterSkin.normalize_id(id)
	if id == skin_id:
		return
	skin_id = id
	visual_root.scale = _visual_scale()
	CharacterSkin.apply(_target_skeleton, skin_id)
	_setup_first_person_fade()
	_apply_profile_skin()


func car_begin() -> void:
	if car_busy or is_puppet:
		return
	car_busy = true
	set_lock(&"car", true)
	velocity = Vector3.ZERO
	_car_saved = {"layer": collision_layer, "mask": collision_mask, "vpos": visual_root.position}
	collision_layer = 0
	collision_mask = 0
	if _anim_tree != null:
		_anim_tree.active = false
	var wc: Node = get_node_or_null("Weapons")
	if wc != null and bool(wc.get("equipped")):
		wc.call("unequip")   # no weapon in the hands during the animation


## Back to normal control at pos, looking along heading_yaw (visual yaw, atan2(dir.x, dir.z)).
func car_end(pos: Vector3, heading_yaw: float) -> void:
	if not car_busy:
		return
	car_busy = false
	set_lock(&"car", false)
	collision_layer = int(_car_saved.get("layer", collision_layer))
	collision_mask = int(_car_saved.get("mask", collision_mask))
	visual_root.position = _car_saved.get("vpos", Vector3.ZERO)
	visual_root.rotation = Vector3.ZERO   # the seat followed the tilted vehicle: stand upright again
	visual_root.scale = _visual_scale()
	visual_root.global_rotation.y = heading_yaw
	_place_on_ground(pos)
	if _anim_player != null:
		_anim_player.stop()
	if _anim_tree != null and not _dead:
		_anim_tree.active = true
		_last_state = &""
		if _anim_playback != null:
			_anim_playback.start(&"locomotion")


## Thrown out of a MOVING car (CarExit._bail_out): control comes back like car_end(), but the body does NOT stand up and is not moved.
## The caller starts the ragdoll right after, from the pose the body has now; car_eject_settle() runs two physics frames later.
func car_eject(hips: Vector3) -> void:
	if not car_busy:
		return
	car_busy = false
	set_lock(&"car", false)
	collision_layer = int(_car_saved.get("layer", collision_layer))
	collision_mask = int(_car_saved.get("mask", collision_mask))
	var vt := visual_root.global_transform
	global_position = hips
	visual_root.global_transform = vt   # the drawn body stays exactly where it is (only the capsule moved)


## The ragdoll owns the bones now: the model root stands upright again (the get-up clip lines up on an UPRIGHT root).
func car_eject_settle() -> void:
	visual_root.position = _car_saved.get("vpos", Vector3.ZERO)
	visual_root.rotation = Vector3.ZERO
	visual_root.scale = _visual_scale()


## Remote body knocked down / getting up / standing again, driven by its owner (LanNet._fall). Never overrides death.
func puppet_fall(state: int, pos: Vector3, vel: Vector3, impulse: Vector3, yaw: float = 0.0, dur: float = 0.0) -> void:
	if not is_puppet or puppet_dead or state == puppet_fall_state:
		return
	if (state == 2 or state == 3) and Time.get_ticks_msec() - _puppet_getup_end_ms < 4000:
		return   # this get-up already ran here: a late repeat of the network event must not play it again
	set_meta("fall_ms", Time.get_ticks_msec())
	if state == 1:
		_puppet_cancel_getup()
		_puppet_getup_end_ms = -100000   # a new fall: the get-up after it must play even if it comes soon
		puppet_fall_state = state
		if _anim_tree != null:
			_anim_tree.active = false
		if _head_look != null:
			_head_look.active = false
		_puppet_go_limp(vel, impulse)
		return
	# physical get-up (dur 0): the ragdoll stays on and follows the owner's pose stream. Also a late joiner's first sight of it.
	if (state == 2 or state == 3) and dur <= 0.5 and _ragdoll != null:
		_puppet_go_limp(Vector3.ZERO, Vector3.ZERO)
		puppet_fall_state = state
		return
	if (state == 2 or state == 3) and _puppet_begin_getup(state == 2, pos, yaw, dur):
		puppet_fall_state = state
		return
	# 0: standing again (or a get-up that could not be played): the body is back on the animation tree
	if puppet_fall_state >= 2:
		_puppet_getup_end_ms = Time.get_ticks_msec()
	puppet_fall_state = state
	_puppet_cancel_getup()
	var handover := false
	if _ragdoll != null and _ragdoll.active:   # end of a physical get-up: blend from the ragdoll pose, like the owner does
		_ensure_getup_blend()
		_getup_blend.capture(_target_skeleton, _ragdoll)
		_ragdoll.stop()
		handover = true
	if _pose_sync != null:
		_pose_sync.clear()
	_puppet_resume_tree()
	if handover:
		_getup_blend.arm(_target_skeleton, 0.35)


func _puppet_go_limp(vel: Vector3, impulse: Vector3) -> void:
	if _anim_tree != null:
		_anim_tree.active = false
	if _head_look != null:
		_head_look.active = false
	if _ragdoll != null and not _ragdoll.active:   # already limp (a failed get-up): do not restart the simulation
		_ragdoll.set_knock_muscles()
		_ragdoll.set_brace(1.0)
		_ragdoll.start(vel, impulse)


func _puppet_resume_tree() -> void:
	if _anim_tree != null:
		_anim_tree.active = true
		if _anim_playback != null:
			_anim_playback.start(&"locomotion")
			_last_state = &"locomotion"
	if _head_look != null:
		_head_look.active = true
