extends "res://vehicles/helicopter/HeliBuild.gd"


# ───────────────────────────────────────────── public API ─────────────────────────────────────────────

func set_piloted(on: bool) -> void:
	piloted = on
	if on:
		chassis.freeze = false
		_parked_t = 0.0
		_grace = maxf(_grace, 3.0)             # un-freezing / spin-up: contact spikes must never blow it up
		_prev_v = Vector3.ZERO
	else:
		_ext = {"pitch": 0.0, "roll": 0.0, "yaw": 0.0, "lift": false, "descend": false}
		_stop_engine()


## For the touch HUD / the player script (section 3): stick -1..1 (pitch + = nose down = forward, roll + = right, yaw + = turn right), lift / descend buttons.
func set_controls(pitch: float, roll: float, yaw: float, lift: bool, descend: bool) -> void:
	_ext = {"pitch": clampf(pitch, -1.0, 1.0), "roll": clampf(roll, -1.0, 1.0), "yaw": clampf(yaw, -1.0, 1.0), "lift": lift, "descend": descend}


func teleport(xf: Transform3D) -> void:
	_grace = 1.5
	chassis.linear_velocity = Vector3.ZERO
	chassis.angular_velocity = Vector3.ZERO
	chassis.global_transform = xf
	global_transform = xf
	engine_on = false
	rotor_power = 0.0
	_collective = COLLECTIVE_HOVER
	lift_cut = false
	_lift_gate = 1.0


## Map change: the pilot (if any) is put out at once and the engine stops, so nothing of this world travels to the next one.
func force_release() -> void:
	if _enter_t >= 0.0:   # تغيرت الخريطة أثناء حركة الركوب: نلغيها قبل ما تنتقل الهليكوبتر للمخزن
		_enter_t = -1.0
		var p := _enter_p
		_enter_p = null
		if p != null and is_instance_valid(p) and p.car_busy:
			var t := _tc()
			if t != null:
				t.set_heli_getout(false)
				t.set_car_mode(false, false)
			p.car_end(p.global_position, p.visual_root.global_rotation.y)
			p.visual_root.visible = true
	if _pilot != null and is_instance_valid(_pilot):
		_exit(_pilot, false)


func speed_kmh() -> float:
	return chassis.linear_velocity.length() * 3.6 if chassis != null else 0.0


func altitude() -> float:
	return chassis.global_position.y if chassis != null else 0.0


func height_above_ground() -> float:
	return _agl


# ───────────────────────────────────────────── engine ─────────────────────────────────────────────

func _start_engine() -> void:
	if engine_on or wrecked:
		return                            # a wrecked rotor can never start again
	engine_on = true                       # the sound follows engine_on / rotor_power (section 5)


func _stop_engine() -> void:
	if not engine_on:
		return
	engine_on = false


## A helicopter setting of the gear button (TouchControls.heli_settings). Missing = ON, so without the HUD everything stays enabled.
func _opt(id: String) -> bool:
	return bool(_opts.get(id, true))


## Settings that change the body itself (collision shapes, CCD, inertia, damping): applied only when the switch changes.
func _apply_body_opts() -> void:
	var cab := _opt("col_cabin")
	if cab != _last_cabin:
		_last_cabin = cab
		_cs_cabin.set_deferred("disabled", not cab)
	var tail := _opt("col_tail")
	if tail != _last_tail:
		_last_tail = tail
		for c in _cs_tail:
			c.set_deferred("disabled", not tail)
	var ccd := _opt("ccd")
	if ccd != _last_ccd:
		_last_ccd = ccd
		chassis.continuous_cd = ccd
	var ine := _opt("inertia")
	if ine != _last_inertia:
		_last_inertia = ine
		chassis.inertia = INERTIA if ine else Vector3.ZERO     # zero = Godot works the inertia out from the shapes
	var ad := _opt("ang_damp")
	if ad != _last_adamp:
		_last_adamp = ad
		chassis.angular_damp = 0.6 if ad else 0.0


func _key(k: Key) -> bool:
	return Input.is_physical_key_pressed(k)
