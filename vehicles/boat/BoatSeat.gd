extends Node
## Boarding, leaving, driver pose, camera and controls of the boat.
## Enter: the round get-in button or F (also while swimming beside it). Leave: the door button or E (slower than 15 km/h).
## Drive: gas / brake(reverse) / left / right buttons, or W S A D.

const EYE := Vector3(0.03, 2.15, 1.1)
const STAND := Vector3(0.03, 0.52, 1.17)   # feet on the deck, behind the wheel
const BOARD_DIST := 4.5
const LEAVE_KMH := 15.0
const CAMS := [
	{"name": "خلف القارب", "arm": 8.5, "pitch": -0.22, "fov": 70.0, "fp": false, "up": 2.0},
	{"name": "بعيد", "arm": 15.0, "pitch": -0.28, "fov": 66.0, "fp": false, "up": 2.4},
	{"name": "منظور السائق", "arm": 0.0, "pitch": -0.1, "fov": 80.0, "fp": true, "up": 0.0},
]

var boat
var _pilot: CharacterPlayer
var _tc_node: TouchControls
var _pose: CarPoseModifier
var _prompt_on := false
var _cam_idx := 0
var _cam_reset := false
var _f_prev := false
var _e_prev := false
var _crouch := 0.0
var _crouch_v := 0.0
var _prev_vy := 0.0
var _lever_w := 0.0
var _vr_interp := Node.PHYSICS_INTERPOLATION_MODE_INHERIT


func is_seated() -> bool:
	return _pilot != null


func _ready() -> void:
	process_priority = 60


func _player() -> CharacterPlayer:
	var p := get_tree().get_first_node_in_group("player") as CharacterPlayer
	return p if p != null and not p.is_puppet else null


func _tc() -> TouchControls:
	if _tc_node == null or not is_instance_valid(_tc_node):
		_tc_node = get_tree().get_first_node_in_group("touch_controls") as TouchControls
		if _tc_node != null and not _tc_node.button_pressed.is_connected(_on_button):
			_tc_node.button_pressed.connect(_on_button)
	return _tc_node


func _on_button(id: String) -> void:
	var p := _player()
	if p == null:
		return
	if id == "c_enter" and _pilot == null and _can_board(p):
		enter(p)
	elif id == "c_getout" and _pilot != null:
		leave()
	elif id == "video" and _pilot != null:
		_cam_idx = (_cam_idx + 1) % CAMS.size()
		_cam_reset = true
		_pilot.call("_show_camera_mode_name", String(CAMS[_cam_idx]["name"]))


func _can_board(p: CharacterPlayer) -> bool:
	if _pilot != null or p.is_dead() or p.is_down() or p.car_busy:
		return false
	var l: Vector3 = boat.global_transform.affine_inverse() * p.global_position
	var near := Vector3(clampf(l.x, -1.3, 1.3), l.y, clampf(l.z, -3.8, 3.8))
	return Vector2(l.x - near.x, l.z - near.z).length() < BOARD_DIST - 2.0 and l.y > -3.0 and l.y < 3.5


func _set_prompt(on: bool) -> void:
	var t := _tc()
	if on:
		if t != null:
			t.set_car_prompt(true)
		_prompt_on = true
	elif _prompt_on:
		_prompt_on = false
		if t != null:
			t.set_car_prompt(false)


func _process(delta: float) -> void:
	var p := _player()
	if p == null:
		return
	var f := Input.is_physical_key_pressed(KEY_F)
	var e := Input.is_physical_key_pressed(KEY_E)
	var f_edge := f and not _f_prev
	var e_edge := e and not _e_prev
	_f_prev = f
	_e_prev = e
	if _pilot == null:
		boat.in_throttle = 0.0
		boat.in_steer = 0.0
		var can := _can_board(p)
		_set_prompt(can)
		if can and f_edge:
			enter(p)
		return
	if not is_instance_valid(_pilot) or p.is_dead() or not p.car_busy:
		_release(p)
		return
	if e_edge:
		leave()
		if _pilot == null:
			return
	_read_input()
	_pose_driver(delta)
	_camera(p, delta)


func _read_input() -> void:
	var t := _tc()
	var th := 0.0
	var st := 0.0
	if Input.is_physical_key_pressed(KEY_W) or (t != null and t.car_is_held("c_gas")):
		th += 1.0
	if Input.is_physical_key_pressed(KEY_S) or (t != null and t.car_is_held("c_brake")):
		th -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or (t != null and t.car_is_held("c_right")):
		st += 1.0
	if Input.is_physical_key_pressed(KEY_A) or (t != null and t.car_is_held("c_left")):
		st -= 1.0
	boat.in_throttle = th
	boat.in_steer = st
	if t != null:
		t.set_car_speed(int(round(boat.speed_kmh())))


func enter(p: CharacterPlayer) -> void:
	if not _can_board(p):
		return
	_set_prompt(false)
	if p._swim != null:
		p._swim.reset()
	p.car_begin()
	var t := _tc()
	if t != null:
		t.set_car_mode(true, true)
	_pilot = p
	boat.add_collision_exception_with(p)
	if p._ragdoll != null:
		p._ragdoll.set_vehicle_mode(true)
	p.collision_shape.set_deferred("disabled", true)
	_vr_interp = p.visual_root.physics_interpolation_mode
	p.visual_root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	if p._anim_player != null:
		var clip: String = p._find_clip(["idle"])
		if not clip.is_empty():
			p._anim_player.play(clip, 0.25)
	if p._target_skeleton != null:
		_pose = CarPoseModifier.new()
		p._target_skeleton.add_child(_pose)
	_cam_reset = true
	_crouch = 0.12   # the knees give as he steps on board
	_crouch_v = 0.0


func _pose_driver(delta: float) -> void:
	var p := _pilot
	var xf: Transform3D = boat.get_global_transform_interpolated()
	# knees absorb the slams of the waves (damped spring driven by the vertical acceleration)
	var vy: float = boat.linear_velocity.y
	var acc := clampf((vy - _prev_vy) / maxf(delta, 0.001), -25.0, 25.0)
	_prev_vy = vy
	var dt := minf(delta, 0.033)
	_crouch_v += (acc * 0.12 - _crouch * 90.0 - _crouch_v * 13.0) * dt
	_crouch = clampf(_crouch + _crouch_v * dt, -0.02, 0.16)
	var basis := xf.basis.orthonormalized()
	var lean: float = boat.steer_angle * clampf(absf(boat.forward_speed()) / 12.0, 0.0, 1.0) * 0.28
	var body := basis * Basis(Vector3.BACK, -lean) * Basis(Vector3.UP, PI)
	var feet := xf * STAND
	var vr := p.visual_root
	vr.global_transform = Transform3D(body.scaled_local(p._visual_scale()), feet - basis.y * _crouch)
	p.global_position = boat.global_position + Vector3.UP * 0.9
	p.velocity = Vector3.ZERO
	if _pose == null or not is_instance_valid(_pose):
		return
	for s in ["L", "R"]:
		var side := -1.0 if s == "L" else 1.0     # driver looks -Z: his left is -X
		_pose.arm_target[s] = boat.wheel_grip(side)
		_pose.arm_w[s] = 1.0
		_pose.leg_offset[s] = basis.y * _crouch   # feet stay on the deck while the hips drop
		_pose.leg_w[s] = 1.0
	_lever_w = move_toward(_lever_w, 1.0 if absf(boat.in_throttle) > 0.0 else 0.0, delta * 3.5)
	_pose.arm_target["R"] = (boat.wheel_grip(1.0) as Vector3).lerp(boat.lever_grip(), smoothstep(0.0, 1.0, _lever_w))


func _camera(p: CharacterPlayer, delta: float) -> void:
	var xf: Transform3D = boat.get_global_transform_interpolated()
	var b := xf.basis.orthonormalized()
	var cp: Dictionary = CAMS[_cam_idx]
	var heading := atan2(b.z.x, b.z.z)
	var fp := bool(cp["fp"])
	var cfg := {
		"anchor": xf * EYE if fp else xf.origin + Vector3.UP * float(cp["up"]),
		"heading": heading, "vel_yaw": heading, "speed": boat.linear_velocity.length(), "slide": 0.0,
		"arm": float(cp["arm"]), "pitch": float(cp["pitch"]), "fov": float(cp["fov"]), "fp": fp, "roll": 0.0,
		"rumble": boat.rpm * 0.08, "lines": smoothstep(14.0, 24.0, boat.linear_velocity.length()),
		"preset": _cam_idx, "exclude": boat.get_rid(), "reset": _cam_reset, "free": false, "shoulder": 0.0}
	if fp:
		cfg["basis"] = b * Basis(Vector3.UP, PI)
	p.drive_camera_rig(cfg, delta)
	_cam_reset = false


func leave() -> void:
	if _pilot == null or boat.speed_kmh() > LEAVE_KMH:
		return
	_release(_pilot)


func _release(p: CharacterPlayer) -> void:
	var t := _tc()
	if t != null:
		t.set_car_mode(false, false)
	boat.in_throttle = 0.0
	boat.in_steer = 0.0
	_pilot = null
	if _pose != null and is_instance_valid(_pose):
		_pose.queue_free()
	_pose = null
	if p == null or not is_instance_valid(p):
		return
	p.visual_root.physics_interpolation_mode = _vr_interp
	if p._ragdoll != null:
		p._ragdoll.set_vehicle_mode(false)
	if not p.is_dead():
		p.collision_shape.disabled = false
	var spot := _exit_spot()
	var fwd: Vector3 = -boat.global_basis.z
	p.car_end(spot, atan2(fwd.x, fwd.z))
	if spot.y < boat.water_y(spot) + 0.3:
		p.global_position = spot   # over deep water: car_end() would snap him to the sea bed; SwimController takes over here
	p.reset_physics_interpolation()
	boat.remove_collision_exception_with.call_deferred(p)


## Dry ground beside the boat if there is some, else into the water next to it (swimming takes over).
func _exit_spot() -> Vector3:
	var space: PhysicsDirectSpaceState3D = boat.get_world_3d().direct_space_state
	var xf: Transform3D = boat.global_transform
	for off in [Vector3(-2.3, 0, 1.0), Vector3(2.3, 0, 1.0), Vector3(-2.3, 0, -1.5), Vector3(2.3, 0, -1.5), Vector3(0, 0, 5.0)]:
		var w: Vector3 = xf * off
		var q := PhysicsRayQueryParameters3D.create(w + Vector3.UP * 3.0, w + Vector3.DOWN * 4.0, 1, [boat.get_rid()])
		var h := space.intersect_ray(q)
		if not h.is_empty() and (h["position"] as Vector3).y > boat.water_y(w) - 0.6 and (h["position"] as Vector3).y < xf.origin.y + 2.5:
			return (h["position"] as Vector3) + Vector3.UP * 0.1
	var side: Vector3 = xf * Vector3(-2.2, 0.0, 1.0)
	side.y = boat.water_y(side) - 0.3
	return side


func _exit_tree() -> void:
	if _pilot != null and is_instance_valid(_pilot):
		var t := _tc_node
		if t != null and is_instance_valid(t):
			t.set_car_mode(false, false)
