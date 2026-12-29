extends "res://world/npc/actor/NpcApi.gd"
const BakeStatus = preload("res://boot/BakeStatus.gd")


func setup(id: int, route_index: int, start_s: float, rng: RandomNumberGenerator) -> bool:
	npc_id = id
	female = NpcCatalog.is_female(id)
	name = "Npc%02d" % id
	_rng = rng
	_speed_factor = rng.randf_range(0.92, 1.08)
	_persona = PersonaScript.make(rng)
	var ps := ResourceTrace.load_res(NpcCatalog.path_of(id)) as PackedScene
	if ps == null:
		push_error("NpcActor: cannot load " + NpcCatalog.path_of(id))
		return false
	_model = ps.instantiate() as Node3D
	if _model == null:
		return false
	add_child(_model)
	_model.scale = Vector3.ONE * BODY_SCALE
	_skel = _find_skeleton(_model)
	_apply_outfit()
	if _skel == null:
		push_error("NpcActor: no Skeleton3D in " + NpcCatalog.path_of(id))
		return false
	_player = AnimationPlayer.new()
	_player.name = "Anim"
	add_child(_player)
	_player.root_node = _player.get_path_to(_model)
	var baked: Dictionary = NpcAnimBank.bake(id, _skel, _model.get_path_to(_skel))
	if baked.is_empty():
		BakeStatus.put("npc", "fail", "شخصية %d" % id)
		push_error("NpcActor: animations of citizen %d could not be built." % id)
		return false
	if BakeStatus.state("npc") != "fail":
		BakeStatus.put("npc", "done", "في الذاكرة")
	_player.add_animation_library(&"", baked["lib"])
	_speeds = baked["speeds"]
	_set_route(route_index, start_s)
	_dir = 1.0 if rng.randf() < 0.5 else -1.0
	_event_t = rng.randf_range(4.0, 20.0)
	_scan_t = rng.randf_range(0.0, 0.12)
	add_to_group("npc")
	_apply_transform(0.0, true)
	_play_for_speed(true)
	_build_hit_parts()
	return true


## Hit zones (layer 2, ray cast of the weapons) and the flinch modifier.
func _build_hit_parts() -> void:
	var h: float = 1.75
	var boxes: Array[Node] = _model.find_children("*", "MeshInstance3D", true, false)
	if not boxes.is_empty():
		var top: float = -INF
		var bottom: float = INF
		for n in boxes:
			var mi := n as MeshInstance3D
			if mi.mesh == null:
				continue
			var b: AABB = mi.global_transform * mi.get_aabb()
			top = maxf(top, b.end.y)
			bottom = minf(bottom, b.position.y)
		if top > bottom:
			h = clampf(top - bottom, 1.5, 2.1)
	_hitbox = HitBoxScript.new()
	_hitbox.set("npc", self)
	_hitbox.set("height_scale", h / 1.8)
	_hitbox.name = "HitBox"
	add_child(_hitbox)


## The flinch modifier exists only while a reaction runs (it frees itself afterwards), so a citizen that was never hit uses exactly the original skeleton pipeline.
func _ensure_react() -> void:
	if _react_mod != null and is_instance_valid(_react_mod):
		return
	_react_mod = HitReactScript.new()
	_react_mod.name = "HitReact"
	_skel.add_child(_react_mod)


func is_dead() -> bool:
	return _dead


## Knocked down by a car (alive but limp): it cannot be run over again until it stands.
func is_down() -> bool:
	return _knocked


func lod() -> int:
	return _lod


## NpcManager: Lod.NEAR / MID / FAR by distance to the player. Nothing of the citizen's state is lost: FAR only stops drawing and animating.
func set_lod(l: int) -> void:
	if _dead or l == _lod:
		return
	var prev: int = _lod
	_lod = l
	visible = l != Lod.FAR
	_logic_acc = 0.0
	_apply_anim_state()
	if prev == Lod.FAR:
		_far_acc = 0.0
		_play_for_speed(true)


## NpcManager._update_cull: 0 = in the camera's view, 1 = off screen, 2 = behind a wall. Only for citizens farther than CULL_MIN_DIST. The citizen
## keeps its place on its route and keeps thinking (every CULL_TICK s); only the animation is paused, so nothing is lost and nobody is removed.
func set_cull(c: int) -> void:
	if c != 2:
		_occ_n = 0
	if _dead or c == _cull:
		return
	_cull = c
	_far_acc = 0.0
	_apply_anim_state()


func cull() -> int:
	return _cull


## Result of one wall test from the camera. Two "hidden" results in a row are needed before the citizen counts as behind a wall; one "seen" result wakes it at once.
func note_occluded(blocked: bool) -> void:
	if blocked:
		_occ_n += 1
		if _occ_n >= 2:
			set_cull(2)
	else:
		set_cull(0)


## The AnimationPlayer follows from the LOD and the cull state: paused when hidden (FAR), culled, or a limp ragdoll body; MID is stepped by hand
## (advance() every MID_TICK, see NpcBehavior._mid_advance); NEAR is driven by the engine every frame as before.
func _apply_anim_state() -> void:
	if _player == null:
		return
	var paused: bool = _lod == Lod.FAR or _cull != 0 or (_knocked and _getup_t < 0.0)
	_player.active = not paused
	var manual: bool = _lod == Lod.MID and not paused and not puppet and not _knocked and not _dead
	var want: int = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL if manual else AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
	if int(_player.callback_mode_process) != want:
		_player.callback_mode_process = want as AnimationMixer.AnimationCallbackModeProcess


## Dead / knocked-down citizens play their own clips (get-up) on the engine's clock: never leave the player in manual mode there.
func _ensure_auto_anim() -> void:
	if _player != null and int(_player.callback_mode_process) != AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE:
		_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE


func fast_clip() -> StringName:
	return &"jog" if female else &"run"


func set_gait(g: int) -> void:
	gait = g


func current_route() -> int:
	return _route_index


func is_standing() -> bool:
	return _pause_t > 0.0


func reaction() -> int:
	return _react


func target_speed() -> float:
	var v: float = 0.0
	match gait:
		Gait.WALK:
			v = WALK_SPEED * _speed_factor
			if _stroll_t > 0.0:
				v *= STROLL_FACTOR
		Gait.RUN:
			v = RUN_SPEED_WOMEN if female else RUN_SPEED_MEN
			if _react == React.FLEE:
				v = _flee_speed(v)
	return v * LIMP_FACTOR if _limp_t > 0.0 else v


func _set_route(index: int, start_s: float) -> void:
	_route_index = index
	_route = NpcPathData.smooth_route(index)
	_s = start_s
	_dir = 1.0
