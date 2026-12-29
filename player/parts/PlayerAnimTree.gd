extends "res://player/parts/PlayerMovement.gd"


func _skin_scale() -> float:
	return CharacterSkin.scale_of(skin_id) * PLAYER_SIZE_MULT


func _visual_scale() -> Vector3:
	return model_scale * _skin_scale()


func _natural_speed(clip_alias: String, fallback: float) -> float:
	# Real ground speed of the clip (measured from its hips travel); fall back to the design speed.
	# Measured at Y Bot size: a smaller skin has its feet moving proportionally slower, so both scale by the skin ratio.
	var measured: float = float(AnimationCatalog.natural_speeds.get(clip_alias, 0.0))
	if measured >= fallback * 0.5 and measured <= fallback * 2.0:
		return measured * _skin_scale()
	return fallback * _skin_scale()


func _wrap_time_scale(inner: AnimationNode) -> AnimationNodeBlendTree:
	# State = BlendTree: inner("bs") -> TimeScale("ts") -> output. Lets us match foot speed to ground speed.
	var tree := AnimationNodeBlendTree.new()
	tree.add_node(&"bs", inner, Vector2(0.0, 0.0))
	tree.add_node(&"ts", AnimationNodeTimeScale.new(), Vector2(300.0, 0.0))
	tree.connect_node(&"ts", 0, &"bs")
	tree.connect_node(&"output", 0, &"ts")
	return tree


## running_slide gets a second input: a loop cut from the same clip, blended in while the slide pose is held on a slope.
func _add_slide_loop(tree: AnimationNodeBlendTree, clip_name: String) -> void:
	if not _anim_player.has_animation_library(&"slide_gen"):
		var library := AnimationLibrary.new()
		library.add_animation(&"loop", preload("res://player/movement/SlideClips.gd").make_loop(_anim_player.get_animation(clip_name)))
		_anim_player.add_animation_library(&"slide_gen", library)
	var loop_node := AnimationNodeAnimation.new()
	loop_node.animation = &"slide_gen/loop"
	tree.add_node(&"loop_clip", loop_node, Vector2(300.0, 200.0))
	tree.add_node(&"loop", AnimationNodeBlend2.new(), Vector2(500.0, 0.0))
	tree.disconnect_node(&"output", 0)
	tree.connect_node(&"loop", 0, &"ts")
	tree.connect_node(&"loop", 1, &"loop_clip")
	tree.connect_node(&"output", 0, &"loop")


func _build_locomotion_tree(idle_clip: String) -> AnimationNodeBlendTree:
	# One state for stand -> walk -> run -> sprint:
	#   idle ------------------------------------+
	#   BlendSpace1D (gait) -> TimeScale --------> Blend2 (idle <-> locomotion) -> output
	# TimeScale sits only on the locomotion branch, so idle keeps its own pace.
	var tree := AnimationNodeBlendTree.new()
	tree.add_node(&"bs", _locomotion_space, Vector2(0.0, 120.0))
	tree.add_node(&"ts", AnimationNodeTimeScale.new(), Vector2(260.0, 120.0))
	tree.connect_node(&"ts", 0, &"bs")
	if idle_clip.is_empty():
		tree.connect_node(&"output", 0, &"ts")
		return tree
	var idle_node := AnimationNodeAnimation.new()
	idle_node.animation = idle_clip
	tree.add_node(&"idle", idle_node, Vector2(0.0, 0.0))
	var mix := AnimationNodeBlend2.new()
	if "sync" in mix:
		mix.set("sync", true) # both branches keep advancing, no pops when one fades back in
	tree.add_node(&"mix", mix, Vector2(520.0, 60.0))
	tree.connect_node(&"mix", 0, &"idle")
	tree.connect_node(&"mix", 1, &"ts")
	tree.connect_node(&"output", 0, &"mix")
	return tree


func _xfade_for(from_state: StringName, to_state: StringName) -> float:
	# Longer, eased crossfades: nothing snaps. Quick enough only where the body itself changes abruptly (touchdown).
	var turn_xfade: float = IdleTurnData.xfade(from_state, to_state)   # section 8: turning on the spot
	if turn_xfade >= 0.0:
		return turn_xfade
	if to_state == &"climb_out":
		return 0.20
	if to_state == &"swim_hold":
		return 0.25
	if from_state == &"climb_out":
		return 0.35
	if to_state == &"jump" or to_state == &"run_jump":
		return 0.18
	if to_state == &"land":
		return 0.14
	if to_state == &"roll":
		return 0.10 # the clip now starts in the air, a short blend from the fall pose
	if from_state == &"roll":
		return 0.40
	if to_state == &"fall_loop":
		return 0.38 if (from_state == &"jump" or from_state == &"run_jump") else 0.32
	if from_state == &"land":
		return 0.42
	if from_state == &"jump" or from_state == &"run_jump":
		return 0.28
	if from_state == &"fall_loop":
		return 0.30
	if to_state == &"turn_left" or to_state == &"run_turn_right" or to_state == &"turn_180":
		return 0.20
	if to_state == &"idle":
		return 0.55 # settle into the stance instead of snapping
	if from_state == &"idle":
		return 0.30
	if to_state == &"crouch_idle" or to_state == &"sneak_walk" or from_state == &"crouch_idle" or from_state == &"sneak_walk":
		return 0.45
	return 0.45


func _set_time_scale(state: StringName, value: float) -> void:
	_anim_tree.set("parameters/%s/ts/scale" % String(state), clampf(value, 0.3, 3.0))


func _character_basis() -> Basis:
	# Orientation of the visible character (body yaw + the visual's own turn), model offset removed.
	return global_basis * Basis(Vector3.UP, visual_root.rotation.y - deg_to_rad(model_yaw_degrees))


func _setup_animation_tree() -> void:
	if _anim_player == null or _animation_names.is_empty():
		return

	var machine := AnimationNodeStateMachine.new()

	# Blend points sit at each clip's real ground speed so feet don't slide while blending.
	var walk_nat := _natural_speed("walk", walk_speed)
	var slow_nat := _natural_speed("slow_run", run_speed)
	var fast_nat := _natural_speed("fast_run", sprint_speed)
	_compute_gait_time_scales(walk_nat, slow_nat, fast_nat)
	_strafe_ref_speed = _natural_speed("strafe_left", walk_speed)
	_crouch_ref_speed = _natural_speed("sneak_walk", crouch_speed)

	_locomotion_space = AnimationNodeBlendSpace1D.new()
	# Blend axis is GAIT (not m/s): walk = 1, run = 2, sprint = 3.
	_locomotion_space.min_space = 0.0
	_locomotion_space.max_space = 3.0
	if "sync" in _locomotion_space:
		# Clips were phase-aligned and resampled to one cycle by AnimationCatalog, so syncing is safe here.
		_locomotion_space.set("sync", AnimationCatalog.sync_ready)
	_add_blend_1d_point(_locomotion_space, "walk", 1.0)
	_add_blend_1d_point(_locomotion_space, "slow_run", 2.0)
	_add_blend_1d_point(_locomotion_space, "fast_run", 3.0)

	_strafe_space = AnimationNodeBlendSpace2D.new()
	_strafe_space.blend_mode = AnimationNodeBlendSpace2D.BLEND_MODE_INTERPOLATED
	_add_blend_2d_point(_strafe_space, "strafe_left", Vector2(-1.0, 0.0))
	_add_blend_2d_point(_strafe_space, "strafe_right", Vector2(1.0, 0.0))
	_add_blend_2d_point(_strafe_space, "walk", Vector2(0.0, -1.0))
	_add_blend_2d_point(_strafe_space, "walk_back", Vector2(0.0, 1.0))
	var idle_clip_name: String = _find_clip(["idle"])
	_has_idle_blend = not idle_clip_name.is_empty()
	machine.add_node("locomotion", _build_locomotion_tree(idle_clip_name))
	machine.add_node("strafe", _wrap_time_scale(_strafe_space))

	for alias_name in ["idle", "sneak_walk", "crouch_idle", "fall_loop", "jump", "run_jump", "land", "turn_left", "run_turn_right", "turn_180", "roll", "swim", "swim_idle", "swim_hold", "climb_out"] + MovementSystem.STATE_ALIASES + IdleTurnData.STATE_ALIASES:
		var clip_name := _find_clip([alias_name])
		if clip_name.is_empty():
			continue
		var node := AnimationNodeAnimation.new()
		node.animation = clip_name
		var state_name := StringName(alias_name)
		if alias_name in ["sneak_walk", "land", "jump", "run_jump", "roll"] or alias_name in MovementSystem.STATE_ALIASES or alias_name in IdleTurnData.STATE_ALIASES:
			var wrapped: AnimationNodeBlendTree = _wrap_time_scale(node)
			if alias_name == "running_slide":
				_add_slide_loop(wrapped, clip_name)
			machine.add_node(state_name, wrapped)
		else:
			machine.add_node(state_name, node)
		_clip_states[clip_name] = state_name

	for clip_alias in ["walk", "slow_run", "fast_run", "strafe_left", "strafe_right", "walk_back"]:
		var resolved := _find_clip([clip_alias])
		if not resolved.is_empty():
			_clip_states[resolved] = &"locomotion" if clip_alias in ["walk", "slow_run", "fast_run"] else &"strafe"

	var states: Array[StringName] = [&"locomotion", &"strafe"]
	for alias_name in ["idle", "sneak_walk", "crouch_idle", "fall_loop", "jump", "run_jump", "land", "turn_left", "run_turn_right", "turn_180", "roll", "swim", "swim_idle", "swim_hold", "climb_out"] + MovementSystem.STATE_ALIASES + IdleTurnData.STATE_ALIASES:
		if machine.has_node(StringName(alias_name)):
			states.append(StringName(alias_name))
	for from_state in states:
		for to_state in states:
			if from_state == to_state:
				continue
			var transition := AnimationNodeStateMachineTransition.new()
			transition.xfade_time = _xfade_for(from_state, to_state)
			transition.xfade_curve = _smooth_curve()
			machine.add_transition(from_state, to_state, transition)

	# AnimationNodeStateMachine has no "start_node" property in Godot 4.
	# The entry point is the built-in "Start" node: connect it to the first state with an AUTO transition.
	# "locomotion" already contains idle (gait 0), so it is the natural entry state.
	var initial_state: StringName = &"locomotion"
	var entry_transition := AnimationNodeStateMachineTransition.new()
	entry_transition.advance_mode = AnimationNodeStateMachineTransition.ADVANCE_MODE_AUTO
	entry_transition.xfade_time = 0.0
	machine.add_transition(&"Start", initial_state, entry_transition)

	_anim_tree.tree_root = machine
	_anim_tree.anim_player = _anim_tree.get_path_to(_anim_player)
	# Track paths are relative to the character root (the AnimationPlayer's root_node).
	var animation_root: Node = _anim_player.get_node_or_null(_anim_player.root_node)
	if animation_root != null:
		_anim_tree.root_node = _anim_tree.get_path_to(animation_root)
	_anim_tree.active = true
	_anim_playback = _anim_tree.get("parameters/playback") as AnimationNodeStateMachinePlayback
	if _anim_playback != null:
		_anim_playback.start(initial_state)
		_last_state = initial_state
