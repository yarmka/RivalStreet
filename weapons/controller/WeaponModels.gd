extends "res://weapons/controller/WeaponEquip.gd"


# ───────────────────────────── مقاطع وضعية البندقية ─────────────────────────────

func _set_rifle(on: bool) -> void:
	if not USE_RIFLE_ANIMS or on == _rifle_on:
		return
	var ap := player.get("_anim_player") as AnimationPlayer
	if ap == null:
		return
	var lib := ap.get_animation_library(&"")
	if lib == null:
		return
	if on and _rifle.is_empty():
		_load_rifle(lib)
	if _rifle.is_empty():
		return
	_rifle_on = on
	# The clip copies (8 clips, ~60 ms in total) used to run inside this one frame = a big hitch on every fists <-> weapon switch.
	# Now they are queued and one clip is copied per frame (idle first, it is the one on screen).
	_copy_queue.clear()
	for clip in RIFLE_CLIPS:
		if not lib.has_animation(clip):
			continue
		var src: Animation = _rifle.get(RIFLE_CLIPS[clip]) if on else _orig.get(clip)
		if src != null:
			_copy_queue.append([src, lib.get_animation(clip)])
	_apply_loco(on)


## Flash size per weapon (the pistol flash was as long as a rifle one = bigger than the whole gun).
func _flash_size() -> float:
	match weapon_id:
		"pistol": return 0.5
		"sniper": return 0.9
		"shotgun": return 0.85
		"uzi": return 0.6
		"akm": return 0.8
		_: return 0.75


func _pump_copy() -> void:
	if _copy_queue.is_empty():
		return
	var e: Array = _copy_queue.pop_front()
	_copy_anim(e[0], e[1])


func _load_rifle(lib: AnimationLibrary) -> void:
	var first := lib.get_animation("idle")
	if first == null or first.get_track_count() == 0:
		return
	if not _SHARED_RIFLE.is_empty():
		_rifle = _SHARED_RIFLE
		_norm_state = _SHARED_NORM
		_rifle_state = _SHARED_RSTATE
		for clip in RIFLE_CLIPS:
			if lib.has_animation(clip):
				_orig[clip] = lib.get_animation(clip).duplicate(true)
		return
	var sp := NodePath(String(first.track_get_path(0)).get_slice(":", 0))
	var files: Array = []
	for f in RIFLE_CLIPS.values():
		if not String(f).begins_with("@") and not files.has(f):
			files.append(f)
	files.append_array(EXTRA_CLIPS)
	for f in files:
		var a: Animation = AnimationCatalog._load_clip(ANIM_DIR % f, sp, "r_" + f)
		if a == null and RIFLE_FALLBACK.has(f):
			# الملف الأصلي غير موجود في المشروع: استخدم أقرب مقطع موجود بدلاً من إلغاء كل أنميشن السلاح
			a = AnimationCatalog._load_clip(ANIM_DIR % RIFLE_FALLBACK[f], sp, "r_" + f)
		if a == null:
			push_warning("WeaponController: مقطع غير موجود/غير مستورد: " + f)
			if not REQUIRED_RIFLE_CLIPS.has(f):
				continue   # اختياري: يبقى المقطع العادي لهذه الحالة
			_rifle.clear()   # فقط المشي/الجري إجباريان
			return
		_rifle[f] = a
	if _rifle.has("Rifle_Jump"):
		for k in JUMP_AIR:
			_rifle[k] = _window(_rifle["Rifle_Jump"], float(JUMP_AIR[k]))
	for clip in RIFLE_CLIPS:
		if lib.has_animation(clip):
			_orig[clip] = lib.get_animation(clip).duplicate(true)
	_prepare_loco()
	_SHARED_RIFLE = _rifle
	_SHARED_NORM = _norm_state
	_SHARED_RSTATE = _rifle_state
