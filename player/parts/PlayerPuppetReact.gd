extends "res://player/parts/PlayerPuppet.gd"


func _ensure_getup_blend() -> void:
	if _getup_blend == null and _target_skeleton != null:
		_getup_blend = GetUpBlend.new()
		_getup_blend.name = "GetUpBlend"
		_getup_blend.active = false
		_target_skeleton.add_child(_getup_blend)


## REMOTE body: the owner started a get-up (face up / face down). Same clip, same place, same direction, same length.
func _puppet_begin_getup(up: bool, pos: Vector3, yaw: float, dur: float) -> bool:
	if _ragdoll == null or _target_skeleton == null or _anim_player == null or not _ragdoll.active:
		return false
	var clip: StringName = GetUpData.clip_for(up)
	if not _anim_player.has_animation(clip):
		return false
	var anim: Animation = _anim_player.get_animation(clip)
	_ensure_getup_blend()
	_getup_blend.capture(_target_skeleton, _ragdoll)
	if dur > 0.5:                                # (a recovery from the heartbeat carries no place / direction: keep the body as it lies)
		global_position = pos
		visual_root.global_rotation.y = yaw
		set_meta("tp", pos)
		set_meta("ty", yaw)
	_ragdoll.stop()
	_getup_blend.arm(_target_skeleton, GetUpData.MIX_TIME, anim, anim.length / dur if dur > 0.5 else 1.0)
	if _anim_tree != null:
		_anim_tree.active = false
	if _head_look != null:
		_head_look.active = false
	_anim_player.speed_scale = anim.length / dur if dur > 0.5 else 1.0
	_anim_player.play(clip)
	_puppet_getup_token += 1
	var tok: int = _puppet_getup_token
	var secs: float = (dur if dur > 0.5 else anim.length) + 0.3
	get_tree().create_timer(secs).timeout.connect(func() -> void:
		if tok == _puppet_getup_token and puppet_fall_state != 0:
			puppet_fall_state = 0
			_puppet_cancel_getup()
			_puppet_resume_tree())   # the owner's "standing" event normally arrives first; this only covers a lost one
	return true


func _puppet_cancel_getup() -> void:
	if _puppet_getup_token >= 0 and puppet_fall_state >= 2:
		_puppet_getup_end_ms = Time.get_ticks_msec()
	_puppet_getup_token += 1
	if _getup_blend != null:
		_getup_blend.disarm()
	if _anim_player != null and _anim_player.is_playing():
		_anim_player.stop()
		_anim_player.speed_scale = 1.0


## REMOTE body: one pose packet of the owner's ragdoll (LanNet._rag_pose).
func puppet_ragdoll_pose(data: PackedByteArray) -> void:
	if not is_puppet or _ragdoll == null or not (puppet_dead or puppet_fall_state != 0):
		return
	if _pose_sync == null:
		_pose_sync = RagdollPoseSync.new()
		add_child(_pose_sync)
	_pose_sync.push(data, _ragdoll.bones.size())


## REMOTE body: its owner was hit / stumbled (LanNet._react). The same spring reaction plays here, from the same numbers.
func puppet_react(zone: String, dir: Vector3, strength: float) -> void:
	if not is_puppet or puppet_dead or _mv_hub == null:
		return
	var m: Object = _mv_hub.get_module("reaction")
	if m != null:
		m.call("play_remote", zone, dir, strength)


## Hand / shoulder on a wall, as the owner decided it (LanNet._contact).
func puppet_contact(flags: int, pl: Vector3, nl: Vector3, pr: Vector3, nr: Vector3) -> void:
	if not is_puppet or puppet_dead or _mv_hub == null:
		return
	var m: Object = _mv_hub.get_module("env_contact")
	if m != null:
		m.call("play_remote", flags, pl, nl, pr, nr)


func puppet_die(hit_direction: Vector3 = Vector3.ZERO) -> void:
	if puppet_dead or not is_puppet:
		return
	_puppet_cancel_getup()
	puppet_dead = true
	puppet_fall_state = 0
	_dead = true
	GameSfx.play_at(self, "player_death", global_position + Vector3(0.0, 1.2, 0.0))   # the others hear him die
	if _puppet_hitbox != null:
		_puppet_hitbox.set("collision_layer", 0)
	if _anim_tree != null:
		_anim_tree.active = false
	if _head_look != null:
		_head_look.active = false
	if _ragdoll != null:
		_ragdoll.set_death_muscles()
		_ragdoll.start(Vector3.ZERO, hit_direction * 40.0)


## ماب الـFPS: لاعب مشاهد (دخل والمباراة شغالة، ينتظر لين تنتهي): ما أحد يشوفه ولا يقدر أحد يصيبه ولا يتحرك.
## on = إخفاء ومنع؛ off = رجوع طبيعي. الأفاتار عند الباقين يستدعيها LanNet حسب فريق اللاعب.
func set_fps_spectator(on: bool) -> void:
	visible = not on
	if is_puppet:
		if _puppet_hitbox != null and not puppet_dead:
			_puppet_hitbox.set("collision_layer", 0 if on else 2)
		return
	if on:
		if not has_meta("_spec_layer"):
			set_meta("_spec_layer", collision_layer)
		collision_layer = 0
	elif has_meta("_spec_layer"):
		collision_layer = int(get_meta("_spec_layer"))
		remove_meta("_spec_layer")
	set_lock(&"spectator", on)
	if health != null:
		health.invulnerable = on


## The hit zones of a remote player are on (layer 2) only while he is alive AND not a hidden spectator. Called by LanNet on
## every state packet, so a missed revive / spectator message can never leave a player un-hittable (bullets passed through him).
func puppet_refresh_hitbox() -> void:
	if not is_puppet or _puppet_hitbox == null:
		return
	var off: bool = puppet_dead or bool(get_meta("fps_hidden", false))
	var want: int = 0 if off else 2
	if int(_puppet_hitbox.get("collision_layer")) != want:
		_puppet_hitbox.set("collision_layer", want)


func puppet_revive() -> void:
	if not puppet_dead or not is_puppet:
		return
	puppet_dead = false
	puppet_fall_state = 0
	_dead = false
	if _pose_sync != null:
		_pose_sync.clear()
	if _ragdoll != null:
		_ragdoll.stop()
	puppet_refresh_hitbox()
	if _anim_tree != null:
		_anim_tree.active = true
		if _anim_playback != null:
			_anim_playback.start(&"locomotion")
			_last_state = &"locomotion"
	if _head_look != null:
		_head_look.active = true
