extends "res://ui/touch/TouchDraw.gd"


# ---------------------------------------------------------------- Car API (vehicles/Car.gd)
## on = hide the walking controls (and the weapon band of the map); drive = also show the driving buttons.
func set_car_mode(on: bool, drive: bool = false) -> void:
	var changed := car_mode != on or car_drive_ui != (on and drive)
	car_mode = on
	car_drive_ui = on and drive
	if changed:
		car_settings_open = false
		_cs_t = 0.0
		release_all()
		_menu_open = false
		_menu_t = 0.0
		if _wheel != null:
			_wheel.close()
		if _minimap != null and _minimap.has_method("set_car_mode"):
			_minimap.set_car_mode(on)
		_layout()


func refresh_car_buttons() -> void:
	_layout()
	if _canvas != null:
		_canvas.queue_redraw()


## the helicopter's get-out button (the car HUD's door button on its own)
func set_heli_getout(on: bool) -> void:
	if heli_getout != on:
		heli_getout = on
		car_settings_open = false
		_cs_t = 0.0
		release_all()
		_layout()


func heli_held(id: String) -> bool:
	return heli_getout and _btn_touch.has(id)


func set_heli_stats(alt: int, kmh: int) -> void:
	if alt != _heli_alt or kmh != _heli_kmh:
		_heli_alt = alt
		_heli_kmh = kmh
		_canvas.queue_redraw()


## the round "get in" button next to the car (Car.gd): true while the player stands in the car's zone
func set_car_prompt(on: bool, heli: bool = false) -> void:
	var h := heli and on
	if car_prompt != on or _prompt_heli != h:
		car_prompt = on
		_prompt_heli = h
		if not on:
			_btn_touch.erase("c_enter")
		_canvas.queue_redraw()


## the eye button of the FPV drone (DroneSystem.gd): true while the drone hovers above the player
func set_drone_ready(on: bool) -> void:
	if drone_ready != on:
		drone_ready = on
		if not on:
			_btn_touch.erase("d_eye")
		_canvas.queue_redraw()


## DroneView.gd, every frame of the drone view: strike running / vision mode / laser sees a target (redraw only when something changed).
func set_drone_extras(strike: bool, vision: int, aim: bool, track: bool = false) -> void:
	if drone_strike_active != strike or drone_vision_mode != vision or drone_aim_hit != aim or drone_track != track:
		drone_strike_active = strike
		drone_vision_mode = vision
		drone_aim_hit = aim
		drone_track = track
		_canvas.queue_redraw()


## FPV drone view (DroneView.gd): two sticks + a back button; the walking controls and the minimap are hidden.
func set_drone_mode(on: bool, gyro: bool = false) -> void:
	if drone_mode == on and drone_gyro == (on and gyro):
		return
	drone_mode = on
	drone_gyro = on and gyro
	if not on:
		drone_strike_active = false
		drone_vision_mode = 0
		drone_aim_hit = false
		drone_track = false
	release_all()
	_menu_open = false
	_menu_t = 0.0
	car_settings_open = false
	_cs_t = 0.0
	if _wheel != null:
		_wheel.close()
	if _minimap != null:
		_minimap.visible = not on
	_layout()


func heli_setting_on(id: String) -> bool:
	return bool(heli_settings.get(id, true))


func car_setting_on(id: String) -> bool:
	return bool(car_settings.get(id, false))


func car_is_held(id: String) -> bool:
	return (car_drive_ui or car_gunner or car_passenger) and _btn_touch.has(id)


func set_bike_auto(on: bool) -> void:
	if bike_auto != on:
		bike_auto = on
		_canvas.queue_redraw()


func set_bike_gear(gear: int) -> void:
	if gear != _bike_gear:
		_bike_gear = gear
		_canvas.queue_redraw()


func set_car_speed(kmh: int) -> void:
	if kmh != _car_kmh:
		_car_kmh = kmh
		_canvas.queue_redraw()


# ---------------------------------------------------------------- Player API
func consume_jump() -> bool:
	var requested := _jump_requested
	_jump_requested = false
	return requested


func consume_crouch() -> bool:
	var requested := _crouch_requested
	_crouch_requested = false
	return requested


func consume_camera_toggle() -> bool:
	var requested := _camera_requested
	_camera_requested = false
	return requested


func consume_look() -> Vector2:
	var delta := look_delta
	look_delta = Vector2.ZERO
	return delta * look_scale
