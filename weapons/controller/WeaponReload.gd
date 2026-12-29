extends "res://weapons/controller/WeaponShooting.gd"


func reload() -> void:
	if not can_fire or not equipped or _reloading or (state != S.IDLE and state != S.FIRING):
		return
	var am: Array = WeaponDB.ammo(weapon_id)
	var full: int = int(WeaponDB.LIST[WeaponDB.index_of(weapon_id)]["mag"])
	if int(am[0]) >= full or (int(am[1]) <= 0 and not false):
		return
	_rl_tactical = int(am[0]) > 0 and (weapon_id == "m4" or weapon_id == "akm" or weapon_id == "uzi" or weapon_id == "pistol")
	if weapon_id == "shotgun":
		# shell by shell: every shell goes into the magazine the moment it is pushed in, so firing mid-reload keeps what is loaded
		_reloading = true
		state = S.RELOADING
		_reload_id += 1
		var gid := _reload_id
		var need := full - int(am[0])
		if not false:
			need = mini(need, int(am[1]))
		var t0 := 0.45
		var step := 0.5
		_rl_dur = t0 + step * float(need) + 0.35
		_rl_events.clear()
		for i in need:
			var tt := t0 + step * float(i)
			_rl_events.append(tt)
			get_tree().create_timer(tt).timeout.connect(func():
				if gid != _reload_id or not _reloading or not equipped or weapon_id != "shotgun":
					return
				var a2: Array = WeaponDB.ammo("shotgun")
				if int(a2[0]) >= full:
					return
				var rest: int = int(a2[1]) if false else maxi(int(a2[1]) - 1, 0)
				WeaponDB.set_ammo("shotgun", int(a2[0]) + 1, rest)
				_sync_ammo()
				_sfx("mag_in", -6.0))
		get_tree().create_timer(_rl_dur - 0.2).timeout.connect(func():
			if gid == _reload_id and _reloading and equipped and weapon_id == "shotgun":
				_sfx("bolt", -6.0))
		get_tree().create_timer(_rl_dur).timeout.connect(func():
			if gid == _reload_id and _reloading and equipped and weapon_id == "shotgun":
				_reloading = false
				state = S.IDLE)
		return
	var spec := _reload_spec(weapon_id)
	if not spec.is_empty():
		# every weapon with its own timed reload (rpg / akm / uzi / shotgun / sniper): one shared path, the numbers live in _reload_spec
		_reloading = true
		state = S.RELOADING
		var wid := weapon_id
		var rid := 0
		if wid == "rpg":
			_rpg_reload_t0 = Time.get_ticks_msec()
			if _rpg_rocket_node != null:
				_rpg_rocket_node.visible = false
			_rpg_reload_id += 1
			rid = _rpg_reload_id
		else:
			_reload_id += 1
			rid = _reload_id
		var tm := float(spec["time"]) * (0.8 if _rl_tactical else 1.0)   # a round is still in the chamber: no bolt to rack, faster
		_rl_dur = tm
		_rl_events.clear()
		for e in spec["sfx"]:
			if _rl_tactical and String(e[1]) == "bolt":
				continue
			var et := float(e[0]) * (0.8 if _rl_tactical else 1.0)
			_rl_events.append(et)
			_sfx_later(et, String(e[1]))
		get_tree().create_timer(tm).timeout.connect(func():
			var cur := _rpg_reload_id if wid == "rpg" else _reload_id
			if rid == cur and _reloading and equipped and weapon_id == wid:
				_finish_reload()
				state = S.IDLE
				if wid == "rpg" and _rpg_rocket_node != null:
					_rpg_rocket_node.visible = true)
		return
	# M4 / Beretta: the length comes from the animation clip
	_reloading = true
	var empty := int(am[0]) == 0
	play_reload(empty)
	var clip_len := 2.0
	var an := "Reload_Empty" if empty else "Reload"
	if _ap != null and _ap.has_animation(an):
		clip_len = _ap.get_animation(an).length
	var dur: float = clip_len / RELOAD_SPEED
	_reload_id += 1   # bumped BEFORE the delayed sounds are scheduled: they belong to this reload and die with it
	var pid := _reload_id
	_sfx_later(dur * 0.22, "mag_out")
	_sfx_later(dur * 0.58, "mag_in")
	if weapon_id == "pistol" and empty and _ap != null and _ap.has_animation("Rack"):
		# Beretta, empty: new magazine, then Rack. The round count comes from WeaponDB (mag / reserve) when the rack is done.
		var rack_dur: float = _ap.get_animation("Rack").length / RACK_SPEED
		get_tree().create_timer(dur * 0.97).timeout.connect(func():
			if pid != _reload_id or not _reloading or not equipped or state != S.RELOADING:
				return
			_play("Rack", RACK_SPEED)
			_sfx_later(rack_dur * 0.30, "bolt")
			get_tree().create_timer(rack_dur * RELOAD_DONE_AT).timeout.connect(func():
				if pid == _reload_id and _reloading and equipped and state == S.RELOADING:
					_finish_reload()
					state = S.IDLE
					_play("Idle")))
		return
	if empty:
		_sfx_later(dur * 0.80, "bolt")
	# the magazine is full and the weapon is usable at RELOAD_DONE_AT of the clip, not after its slow tail
	get_tree().create_timer(dur * RELOAD_DONE_AT).timeout.connect(func():
		if pid == _reload_id and _reloading and equipped and state == S.RELOADING:
			_finish_reload()
			state = S.IDLE
			_play("Idle"))


## Timed reloads: total time + [delay, sound] list. Add a new weapon here instead of copying a whole block.
func _reload_spec(id: String) -> Dictionary:
	match id:
		"rpg":
			return {"time": RPG_RELOAD_TIME, "sfx": [[0.5, "open"], [1.7, "rocket_in"], [2.4, "tick"]]}
		"akm":
			return {"time": AKM_RELOAD_TIME, "sfx": [[0.4, "mag_out"], [1.3, "mag_in"], [1.9, "bolt"]]}
		"uzi":
			return {"time": UZI_RELOAD_TIME, "sfx": [[0.3, "mag_out"], [1.0, "mag_in"], [1.4, "bolt"]]}
		"sniper":
			return {"time": SNIPER_RELOAD_TIME, "sfx": [[0.5, "mag_out"], [1.8, "mag_in"], [2.6, "bolt"]]}
	return {}


func _finish_reload() -> void:
	if not _reloading:
		return
	_reloading = false
	if _is_puppet:
		return # the remote player's ammo is his own: never touch the local WeaponDB
	var am: Array = WeaponDB.ammo(weapon_id)
	var full: int = int(WeaponDB.LIST[WeaponDB.index_of(weapon_id)]["mag"])
	var chamber := 1 if (_rl_tactical and int(am[0]) > 0) else 0   # tactical reload: +1 round stays in the chamber
	_rl_tactical = false
	if false:   # FPS team map: always a full magazine, the reserve is never touched (unlimited)
		WeaponDB.set_ammo(weapon_id, full + chamber, int(am[1]))
		_sync_ammo()
		return
	var take: int = mini(full + chamber - int(am[0]), int(am[1]))
	WeaponDB.set_ammo(weapon_id, int(am[0]) + take, int(am[1]) - take)
	_sync_ammo()
