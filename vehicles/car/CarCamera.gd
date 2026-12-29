extends "res://vehicles/car/CarBoarding.gd"


const FP_EYE_UP := 0.12    # m: inside view raised
const FP_EYE_FWD := 0.12   # m: inside view moved forward


# ───────────── cinematic camera (boarding / leaving) ─────────────

func _cam_state(p: CharacterPlayer) -> Dictionary:
	return {"anchor": p.camera_pivot.global_position, "yaw": p._camera_yaw, "pitch": p._pitch, "arm": p.spring_arm.spring_length, "fov": p.camera.fov, "fp": false}


## three-quarter view of the driver's side, a bit above the roof line: shows the door and the character
func _side_pose() -> Dictionary:
	var d := -global_transform.basis.x * 0.85 - global_transform.basis.z * 0.5
	d.y = 0.0
	d = d.normalized()
	return {"anchor": global_transform * (Vector3(0.25, 1.0, -0.1) * SIZE_MULT + Vector3(0.0, p_cam_dh, 0.0)), "yaw": atan2(-d.x, -d.z), "pitch": -0.13, "arm": 6.2, "fov": 60.0, "fp": false}


## camera anchor of a preset in car space: a tall car (profile cam_dh) lifts every view; the first-person view can sit at the profile's own eye point
func _cam_anchor(cp: Dictionary) -> Vector3:
	if bool(cp["fp"]):
		# inside view: a bit higher and forward than the seat's eye point so the road is visible (tune FP_EYE_UP / FP_EYE_FWD)
		var eye: Vector3 = p_eye if p_eye != Vector3.ZERO else Vector3(float(cp["x"]), float(cp["h"]) + p_cam_dh, float(cp["z"]))
		return eye + Vector3(0.0, FP_EYE_UP, FP_EYE_FWD)
	return Vector3(float(cp["x"]), float(cp["h"]) + p_cam_dh, float(cp["z"]))


func _seat_pose() -> Dictionary:
	var cp: Dictionary = CAM_PRESETS[_cam_idx]
	var f := global_transform.basis.z
	var anchor: Vector3 = global_transform * _cam_anchor(cp)
	if _turret != null and bool(cp["fp"]):
		anchor = _turret.call("view_anchor", atan2(-f.x, -f.z))
	return {"anchor": anchor, "yaw": atan2(-f.x, -f.z), "pitch": float(cp["pitch"]), "arm": float(cp["arm"]), "fov": float(cp["fov"]), "fp": bool(cp["fp"])}


func _walk_pose(p: CharacterPlayer) -> Dictionary:
	var fw := p.visual_root.global_transform.basis.z
	return {"anchor": p.global_position + Vector3(0.0, p._camera_target_height(), 0.0), "yaw": atan2(-fw.x, -fw.z), "pitch": p.third_person_start_pitch, "arm": p._target_spring_length, "fov": p.walk_fov, "fp": p._dc_prev_fp}


func _mix(a: Dictionary, b: Dictionary, w: float) -> Dictionary:
	return {"anchor": (a["anchor"] as Vector3).lerp(b["anchor"] as Vector3, w), "yaw": lerp_angle(float(a["yaw"]), float(b["yaw"]), w), "pitch": lerpf(float(a["pitch"]), float(b["pitch"]), w),
		"arm": lerpf(float(a["arm"]), float(b["arm"]), w), "fov": lerpf(float(a["fov"]), float(b["fov"]), w), "fp": bool(b["fp"]) and w > 0.97}


func _cin_start(p: CharacterPlayer, mode: int, dur: float, from: Dictionary) -> void:
	_cin = mode
	_cin_t = 0.0
	_cin_dur = maxf(dur, 0.5)
	_cin_from = from
	_cin_last = from


## hands the camera back to the normal player camera (no jump: the last pose equals what the player camera starts from)
func _cin_end(p: CharacterPlayer, release: bool) -> void:
	_cin = 0
	if _cin_locked_player and p != null and is_instance_valid(p):
		p.set_lock(&"car_cin", false)
	_cin_locked_player = false
	if release and p != null and p._dc_active:
		p._drive_cam_stamp = -1000
		p._drive_cam_release()
		if _cam_ign:   # the release put the normal (close) camera back: while he is still leaving the car it stays pulled back and ignores the car
			p._first_person = false
			p._target_spring_length = maxf(p._cam_distance, BOARD_CAM_ARM)
			p.spring_arm.spring_length = p._target_spring_length   # no dip: the arm must not shrink to the close-camera length for a moment
			for rid in [chassis.get_rid(), collision_rid]:
				if (rid as RID).is_valid():
					p.spring_arm.add_excluded_object(rid)


func _cinema(p: CharacterPlayer, delta: float) -> void:
	if p.is_dead():
		_cin_end(p, true)
		return
	_cin_t += delta
	var u := clampf(_cin_t / _cin_dur, 0.0, 1.0)
	var pose: Dictionary
	match _cin:
		1:   # boarding: swing out to the side view, stay with the character, then settle into the driving camera
			var side := _side_pose()
			var sd := side.duplicate()
			sd["yaw"] = float(side["yaw"]) + 0.12 * u
			if u < 0.35:
				pose = _mix(_cin_from, side, smoothstep(0.0, 1.0, u / 0.35))
			elif u < 0.62:
				pose = sd
			else:
				pose = _mix(sd, _seat_pose(), smoothstep(0.0, 1.0, (u - 0.62) / 0.38))
			if u >= 1.0 and state == S.SEATED:
				_cin_end(p, false)
				_cam_reset = true   # same pose as the driving camera: the hand-over is invisible
				return
		2:   # leaving: from the driving camera out to the side view, slow drift while he steps out
			var side2 := _side_pose()
			side2["yaw"] = float(side2["yaw"]) + 0.12 * u
			pose = _mix(_cin_from, side2, smoothstep(0.0, 1.0, minf(u / 0.30, 1.0)))
		4:   # seated: the player camera glides into the driving camera (the hand-over at the end is invisible)
			pose = _mix(_cin_from, _seat_pose(), smoothstep(0.0, 1.0, u))
			if u >= 1.0 and state == S.SEATED:
				_cam_ignore_car(p, false)
				_cin_end(p, false)
				_cam_reset = true
				return
		_:   # 3: back behind the player
			pose = _mix(_cin_from, _door_view_pose(p), smoothstep(0.0, 1.0, u))
	_cin_last = pose
	p.drive_camera_rig({"anchor": pose["anchor"], "heading": pose["yaw"], "vel_yaw": pose["yaw"], "speed": 0.0, "slide": 0.0, "arm": pose["arm"],
		"pitch": pose["pitch"], "fov": pose["fov"], "fp": pose["fp"], "exclude": collision_rid, "reset": true}, delta)
	if _cin == 3:
		p.spring_arm.position.x = lerpf(0.0, p._cam_shoulder, u)   # the shoulder offset of the walking camera eases in (no pop at the end)
		if u >= 1.0:
			_cin_end(p, true)
