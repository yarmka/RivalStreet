extends Node3D
## Animation test arena. Run:  godot res://tools/anim_test/AnimTest.tscn -- [out_dir] [only_step]
## Drives the real Player with scripted input, logs speed/jerk and saves a screenshot strip per step.

var player: CharacterBody3D
var weapons: Node
var cam: Camera3D
var out_dir := "/tmp/animtest"
var only := ""
var steps: Array = []
var si := -1
var t := 0.0
var step_t := 0.0
var frame := 0
var log_lines: PackedStringArray = []
var prev_v := Vector3.ZERO
var prev_yaw := 0.0
var max_acc := 0.0
var max_yawrate := 0.0
var speed_sum := 0.0
var speed_n := 0
var shots := 0
var _swap_k := -1
var _gp1 := Vector3.ZERO
var _gv1 := Vector3.ZERO
var gun_jerk := 0.0
var gun_jerk_sum := 0.0
var gun_jerk_n := 0
var _fire_acc := 0.0
var _rc_max_p := 0.0
var _rc_max_r := 0.0
var sidecam: Camera3D
var burst_i := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0: out_dir = args[0]
	if args.size() > 1: only = args[1]
	DirAccess.make_dir_recursive_absolute(out_dir)
	_build_world()
	_build_steps()
	var ps: PackedScene = load("res://player/Player.tscn")
	player = ps.instantiate()
	add_child(player)
	player.global_position = Vector3(0, 1.0, 0)
	cam = player.get_node_or_null("CameraPivot/SpringArm3D/Camera3D") as Camera3D
	sidecam = Camera3D.new()
	sidecam.fov = 40
	add_child(sidecam)
	await get_tree().create_timer(0.5).timeout
	weapons = player.get_node_or_null("Weapons")
	if weapons != null:
		weapons.call("equip")
	await get_tree().create_timer(0.8).timeout
	_next_step()


func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.55, 0.7, 0.9)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.7, 0.7, 0.75)
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	add_child(sun)
	_box(Vector3(0, -0.5, 0), Vector3(80, 1, 80), Color(0.45, 0.5, 0.42))
	_box(Vector3(6, 1.5, -6), Vector3(0.4, 3, 8), Color(0.7, 0.7, 0.72))     # wall (weapon vs wall clipping)
	_box(Vector3(-4, 0.5, -3), Vector3(1.5, 1, 1.5), Color(0.6, 0.45, 0.3))  # crate (vault/climb)
	for i in 8:   # stripes every 2m to judge speed visually
		_box(Vector3(0, 0.01, -2.0 * i), Vector3(10, 0.02, 0.08), Color(1, 1, 1))


func _box(pos: Vector3, size: Vector3, col: Color) -> void:
	var b := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new(); sh.size = size
	cs.shape = sh
	b.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new(); bm.size = size
	mi.mesh = bm
	var m := StandardMaterial3D.new(); m.albedo_color = col
	mi.material_override = m
	b.add_child(mi)
	b.position = pos
	add_child(b)


func _build_steps() -> void:
	# name, seconds, held actions, aim, crouch
	steps = [
		{"n": "idle", "d": 1.5, "a": [], "aim": false, "c": false},
		{"n": "walk_fwd", "d": 3.0, "a": ["move_forward"], "aim": false, "c": false},
		{"n": "run_fwd", "d": 3.0, "a": ["move_forward", "run"], "aim": false, "c": false},
		{"n": "sprint_fwd", "d": 3.0, "a": ["move_forward", "sprint"], "aim": false, "c": false},
		{"n": "aim_idle", "d": 2.0, "a": [], "aim": true, "c": false},
		{"n": "aim_walk_fwd", "d": 3.0, "a": ["move_forward"], "aim": true, "c": false},
		{"n": "aim_run_fwd", "d": 3.0, "a": ["move_forward", "run"], "aim": true, "c": false},
		{"n": "aim_walk_back", "d": 3.0, "a": ["move_back"], "aim": true, "c": false},
		{"n": "aim_strafe_left", "d": 3.0, "a": ["move_left"], "aim": true, "c": false},
		{"n": "aim_strafe_right", "d": 3.0, "a": ["move_right"], "aim": true, "c": false},
		{"n": "aim_diag_fl", "d": 3.0, "a": ["move_forward", "move_left"], "aim": true, "c": false},
		{"n": "sneak_idle", "d": 2.0, "a": [], "aim": false, "c": true},
		{"n": "sneak_walk", "d": 3.0, "a": ["move_forward"], "aim": false, "c": true},
		{"n": "sneak_aim_idle", "d": 2.0, "a": [], "aim": true, "c": true},
		{"n": "sneak_aim_fwd", "d": 3.0, "a": ["move_forward"], "aim": true, "c": true},
		{"n": "sneak_aim_back", "d": 3.0, "a": ["move_back"], "aim": true, "c": true},
		{"n": "sneak_aim_left", "d": 3.0, "a": ["move_left"], "aim": true, "c": true},
		{"n": "sneak_aim_right", "d": 3.0, "a": ["move_right"], "aim": true, "c": true},
		{"n": "fp_idle", "d": 3.0, "a": [], "aim": false, "c": false, "fp": true},
		{"n": "fp_aim_idle", "d": 3.0, "a": [], "aim": true, "c": false, "fp": true},
		{"n": "fp_aim_walk", "d": 3.5, "a": ["move_forward"], "aim": true, "c": false, "fp": true},
		{"n": "fp_aim_down", "d": 3.0, "a": [], "aim": true, "c": false, "fp": true, "pitch": -0.9},
		{"n": "fp_aim_up", "d": 3.0, "a": [], "aim": true, "c": false, "fp": true, "pitch": 0.8},
		{"n": "fp_sneak_aim", "d": 3.0, "a": [], "aim": true, "c": true, "fp": true},
		{"n": "fp_sneak_walk", "d": 3.5, "a": ["move_forward"], "aim": true, "c": true, "fp": true},
		{"n": "fp_sneak_down", "d": 3.0, "a": [], "aim": true, "c": true, "fp": true, "pitch": -0.9},
		{"n": "side_aim_run", "d": 2.8, "a": ["move_forward", "run"], "aim": true, "c": false, "side": true, "burst": true},
		{"n": "side_aim_walk", "d": 2.8, "a": ["move_forward"], "aim": true, "c": false, "side": true, "burst": true},
		{"n": "side_aim_idle", "d": 2.0, "a": [], "aim": true, "c": false, "side": true, "burst": true},
		{"n": "side_sneak_aim", "d": 2.0, "a": [], "aim": true, "c": true, "side": true, "burst": true},
		{"n": "grip_pistol", "d": 6.0, "a": [], "aim": true, "c": false, "w": "pistol"},
		{"n": "grip_m4", "d": 6.0, "a": [], "aim": true, "c": false, "w": "m4"},
		{"n": "grip_akm", "d": 6.0, "a": [], "aim": true, "c": false, "w": "akm"},
		{"n": "grip_uzi", "d": 6.0, "a": [], "aim": true, "c": false, "w": "uzi"},
		{"n": "grip_shotgun", "d": 6.0, "a": [], "aim": true, "c": false, "w": "shotgun"},
		{"n": "grip_sniper", "d": 6.0, "a": [], "aim": true, "c": false, "w": "sniper"},
		{"n": "grip_rpg", "d": 6.0, "a": [], "aim": true, "c": false, "w": "rpg"},
		{"n": "run_m4", "d": 3.0, "a": ["move_forward", "run"], "aim": true, "c": false, "w": "m4"},
		{"n": "run_akm", "d": 3.0, "a": ["move_forward", "run"], "aim": true, "c": false, "w": "akm"},
		{"n": "run_pistol", "d": 3.0, "a": ["move_forward", "run"], "aim": true, "c": false, "w": "pistol"},
		{"n": "swap_rapid", "d": 6.0, "a": [], "aim": true, "c": false, "swap": true},
		{"n": "ads_m4", "d": 6.0, "a": [], "aim": true, "c": false, "fp": true, "w": "m4", "ads": true},
		{"n": "ads_akm", "d": 6.0, "a": [], "aim": true, "c": false, "fp": true, "w": "akm", "ads": true},
		{"n": "ads_uzi", "d": 6.0, "a": [], "aim": true, "c": false, "fp": true, "w": "uzi", "ads": true},
		{"n": "ads_pistol", "d": 6.0, "a": [], "aim": true, "c": false, "fp": true, "w": "pistol", "ads": true},
		{"n": "ads_shotgun", "d": 6.0, "a": [], "aim": true, "c": false, "fp": true, "w": "shotgun", "ads": true},
		{"n": "gv_akm", "d": 3.0, "a": [], "aim": true, "c": false, "w": "akm", "gv": true},
		{"n": "gv_uzi", "d": 3.0, "a": [], "aim": true, "c": false, "w": "uzi", "gv": true},
		{"n": "gv_shotgun", "d": 3.0, "a": [], "aim": true, "c": false, "w": "shotgun", "gv": true},
		{"n": "fire_m4", "d": 3.0, "a": [], "aim": true, "c": false, "w": "m4", "fire": 0.10},
		{"n": "fire_akm", "d": 3.0, "a": [], "aim": true, "c": false, "w": "akm", "fire": 0.12},
		{"n": "fire_pistol", "d": 3.0, "a": [], "aim": true, "c": false, "w": "pistol", "fire": 0.35},
		{"n": "fire_shotgun", "d": 3.0, "a": [], "aim": true, "c": false, "w": "shotgun", "fire": 0.9},
		{"n": "fire_fp_m4", "d": 3.5, "a": [], "aim": true, "c": false, "w": "m4", "fire": 0.10, "fp": true},
		{"n": "stop_aim_run", "d": 3.0, "a": ["move_forward", "run"], "aim": true, "c": false, "stop_at": 1.6},
	]


func _next_step() -> void:
	_release_all()
	_log_step_end()
	si += 1
	if si >= steps.size():
		_finish()
		return
	var s: Dictionary = steps[si]
	if only != "" and String(s["n"]) != only and not String(s["n"]).begins_with(only):
		_next_step()
		return
	step_t = 0.0
	frame = 0
	burst_i = 0
	if bool(s.get("side", false)):
		sidecam.make_current()
	elif cam != null:
		cam.make_current()
	if s.has("weapon") and weapons != null:
		weapons.call("_select_weapon", String(s["weapon"]))
		weapons.call("equip")
	max_acc = 0.0; max_yawrate = 0.0; speed_sum = 0.0; speed_n = 0; _rc_max_p = 0.0; _rc_max_r = 0.0
	for a in s["a"]:
		Input.action_press(a)
	var want_fp: bool = bool(s.get("fp", false))
	player.call("set_camera_mode", 5 if want_fp else 0)
	player.set("_pitch", float(s.get("pitch", 0.0 if want_fp else player.get("third_person_start_pitch"))))
	if weapons != null and s.has("w"):
		weapons.call("_select_weapon", String(s["w"]))
		weapons.call("equip")
	if weapons != null:
		weapons.set("_aiming", bool(s["aim"]))
	if bool(s["c"]) != bool(player.get("_is_crouched")):
		player.call("set_crouched", bool(s["c"]))


func _release_all() -> void:
	for a in ["move_forward", "move_back", "move_left", "move_right", "run", "sprint", "jump", "crouch"]:
		Input.action_release(a)


func _log_step_end() -> void:
	if si < 0 or si >= steps.size() or speed_n == 0:
		return
	var s: Dictionary = steps[si]
	var line := "%-18s avg_speed=%.2f  max_accel=%.1f m/s2  max_yaw_rate=%.0f deg/s  anim=%s  crouched=%s  gun_accel avg=%.0f max=%.0f m/s2" % [
		s["n"], speed_sum / speed_n, max_acc, rad_to_deg(max_yawrate), _cur_anim(), str(player.get("_is_crouched")), gun_jerk_sum / maxf(gun_jerk_n, 1), gun_jerk]
	gun_jerk = 0.0; gun_jerk_sum = 0.0; gun_jerk_n = 0
	print(line)
	log_lines.append(line)
	speed_n = 0


func _cur_anim() -> String:
	var ap := player.get("_anim_player") as AnimationPlayer
	return String(ap.current_animation) if ap != null else "?"


func _process(delta: float) -> void:
	var rg := weapons.get("_rig") as Node3D if weapons != null else null
	if rg != null:
		var gp := rg.global_position
		var gv := (gp - _gp1) / maxf(delta, 0.0001)
		var ga := (gv - _gv1).length() / maxf(delta, 0.0001)
		if step_t > 0.4 and si >= 0 and si < steps.size(): gun_jerk = maxf(gun_jerk, ga); gun_jerk_sum += ga; gun_jerk_n += 1
		_gp1 = gp; _gv1 = gv


func _physics_process(delta: float) -> void:
	if si < 0 or si >= steps.size() or player == null:
		return
	var s: Dictionary = steps[si]
	step_t += delta
	frame += 1
	var v := Vector3(player.velocity.x, 0, player.velocity.z)
	var acc := (v - prev_v).length() / maxf(delta, 0.0001)
	if step_t > 0.15: max_acc = maxf(max_acc, acc)
	prev_v = v
	if step_t > 0.3:
		speed_sum += v.length(); speed_n += 1
	var vis := player.get("visual_root") as Node3D
	if vis != null:
		var yaw := vis.global_rotation.y
		var dy: float = absf(wrapf(yaw - prev_yaw, -PI, PI)) / maxf(delta, 0.0001)
		if step_t > 0.15: max_yawrate = maxf(max_yawrate, dy)
		prev_yaw = yaw
	if s.has("ads") and weapons != null and step_t > 1.0:
		weapons.set("_ads", true)
	if s.has("swap") and weapons != null:
		var ids := ["m4", "pistol", "akm", "uzi", "shotgun", "sniper", "rpg"]
		var k := int(step_t / 0.25)
		if k != _swap_k:
			_swap_k = k
			weapons.call("_select_weapon", ids[k % ids.size()])
			weapons.call("equip")
			weapons.set("_aiming", true)
			_release_all()
			Input.action_press("move_left" if k % 2 == 0 else "move_right")
			if k % 3 == 0: Input.action_press("run")
	if s.has("pitch") and step_t > 1.2:
		player.set("_pitch", float(s["pitch"]))
		var pv := player.get("camera_pivot") as Node3D
		if pv != null: pv.rotation.x = float(s["pitch"])
	if s.has("stop_at") and step_t > float(s["stop_at"]):
		_release_all()
	if bool(s.get("side", false)):
		var cf := -cam.global_basis.z; cf.y = 0.0; cf = cf.normalized()
		var rt := cf.cross(Vector3.UP)
		sidecam.global_position = player.global_position + rt * 2.4 + Vector3(0, 1.1, 0) - cf * 0.2
		sidecam.look_at(player.global_position + Vector3(0, 1.1, 0) + cf * 0.1, Vector3.UP)
	if bool(s.get("burst", false)) and step_t > 1.0 and frame % 5 == 0 and burst_i < 12:
		_shot("%s_b%02d" % [s["n"], burst_i]); burst_i += 1
	# close-up cameras on the weapon / hands (two angles), then back to the player camera
	if (s.has("w") and not s.has("ads") and not s.has("gv") and not s.has("fire")) or s.get("close", false):
		var f70 := int(float(s["d"]) / delta * 0.78)
		if frame == f70: _close_cam(0)
		if frame == f70 + 4: _shot(String(s["n"]) + "_cA"); _close_cam(1)
		if frame == f70 + 8: _shot(String(s["n"]) + "_cB"); _close_cam(2)
		if frame == f70 + 12: _shot(String(s["n"]) + "_cC"); _close_cam(3)
		if frame == f70 + 16: _shot(String(s["n"]) + "_cD"); _close_cam(4)
		if frame == f70 + 20: _shot(String(s["n"]) + "_cE"); _close_cam(-1)
	if s.has("fire") and weapons != null and step_t > 1.2:
		_fire_acc += delta
		if _fire_acc >= float(s["fire"]):
			_fire_acc = 0.0
			weapons.set("_ammo_in_mag", 99) if weapons.get("_ammo_in_mag") != null else null
			weapons.call("_shoot")
		var rp: Vector3 = weapons.get("_rc_p"); var rr: Vector3 = weapons.get("_rc_r")
		_rc_max_p = maxf(_rc_max_p, rp.z); _rc_max_r = maxf(_rc_max_r, rr.x)
		if frame == int(float(s["d"]) / delta * 0.93):
			var lf := "RECOIL %-8s max_back=%.3f m  max_climb=%.2f deg" % [String(s["w"]), _rc_max_p, _rc_max_r]
			print(lf); log_lines.append(lf)
	if s.has("gv"):
		var g0 := int(float(s["d"]) / delta * 0.7)
		if frame == g0: _gunview(0)
		if frame == g0 + 5: _shot(String(s["n"]) + "_side"); _gunview(1)
		if frame == g0 + 10: _shot(String(s["n"]) + "_top"); _gunview(-1)
	if s.has("ads") and frame == int(float(s["d"]) / delta * 0.9):
		var ikd = weapons.get("_ik")
		var l2 := "ADSERR %-8s sight_in_cam(x,y,depth)=%s" % [String(s["w"]), str(ikd.get("dbg_ads"))]
		print(l2); log_lines.append(l2)
	if s.has("w") and not s.has("ads") and not s.has("gv") and not s.has("fire") and frame == int(float(s["d"]) / delta * 0.72):
		_grip_metrics(String(s["w"]))
	# screenshots at 25 / 60 / 95 % of the step
	for k in [0.25, 0.6, 0.95]:
		var f := int(float(s["d"]) / delta * k)
		if frame == f:
			_shot("%s_%d" % [s["n"], int(k * 100)])
	if step_t >= float(s["d"]):
		_next_step()


var _ccam: Camera3D

func _gun_points() -> PackedVector3Array:
	var pts := PackedVector3Array()
	var rig := weapons.get("_rig") as Node3D if weapons != null else null
	if rig == null: return pts
	for n in rig.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree(): continue
		if mi.skin != null or str(mi.skeleton) != ".." and mi.get_node_or_null(mi.skeleton) is Skeleton3D and mi.skin != null: continue
		var f := mi.mesh.get_faces()
		var gt := mi.global_transform
		var i := 0
		while i < f.size():
			pts.append(gt * f[i]); i += 7
	return pts


func _grip_metrics(wid: String) -> void:
	var pts := _gun_points()
	var sk := player.get("_target_skeleton") as Skeleton3D
	if sk == null or pts.is_empty():
		print("GRIP ", wid, " no points (skinned model?)"); return
	var ikn = weapons.get("_ik")
	if ikn != null:
		var iks: Skeleton3D = ikn.get_skeleton()
		var line0 := "FITGRIP %-8s %s" % [wid, str(ikn.get("dbg_palm"))]
		print(line0); log_lines.append(line0)
		print("SKEL ik=", iks.get_path() if iks != null else "null", " target=", sk.get_path(), " same=", iks == sk, " slave=", ikn.get("_slave"))
	var line := "GRIP %-8s pts=%d" % [wid, pts.size()]
	for side in ["Right", "Left"]:
		var base := "mixamorig_%sHand" % side
		var ids := [sk.find_bone(base), sk.find_bone(base + "Index1"), sk.find_bone(base + "Middle1"), sk.find_bone(base + "Ring1"), sk.find_bone(base + "Pinky1")]
		var pc := Vector3.ZERO
		for i in ids: pc += sk.global_transform * sk.get_bone_global_pose(i).origin
		pc /= ids.size()
		var dmin := 1e9
		for v in pts: dmin = minf(dmin, v.distance_to(pc))
		var tips := []
		for f in ["Index", "Middle", "Ring", "Pinky", "Thumb"]:
			var b := sk.find_bone(base + f + "4")
			if b < 0: b = sk.find_bone(base + f + "3")
			var tp: Vector3 = sk.global_transform * sk.get_bone_global_pose(b).origin
			var dd := 1e9
			for v in pts: dd = minf(dd, v.distance_to(tp))
			tips.append("%.3f" % dd)
		line += "  %s palm=%.3f tips(I,M,R,P,T)=%s" % [side[0], dmin, ",".join(tips)]
	print(line)
	log_lines.append(line)


func _close_cam(angle: int) -> void:
	if _ccam == null:
		_ccam = Camera3D.new(); _ccam.near = 0.02; _ccam.fov = 55
		add_child(_ccam)
	if angle < 0:
		if cam != null: cam.make_current()
		return
	var rig := weapons.get("_rig") as Node3D if weapons != null else null
	if rig == null: return
	var bb: Basis = player.global_basis
	var vr := player.get("visual_root") as Node3D
	var sk := player.get("_target_skeleton") as Skeleton3D
	var look_at_p: Vector3 = rig.global_position
	if sk != null:
		var rh := sk.find_bone("mixamorig_RightHand")
		var lh := sk.find_bone("mixamorig_LeftHand")
		if rh >= 0 and lh >= 0:
			look_at_p = sk.global_transform * ((sk.get_bone_global_pose(rh).origin + sk.get_bone_global_pose(lh).origin) * 0.5)
	var fwd: Vector3 = -(player.get("camera_pivot") as Node3D).global_basis.z
	fwd.y = 0.0; fwd = fwd.normalized()
	var right := fwd.cross(Vector3.UP).normalized()
	var offs: Vector3
	match angle:
		0: offs = -right * 0.55 + Vector3.UP * 0.10            # left side of the player
		1: offs = right * 0.55 + Vector3.UP * 0.10             # right side
		3: offs = fwd * 0.55 + right * 0.4 + Vector3.UP * 0.1                       # front-right
		4: offs = Vector3.UP * 0.65 - fwd * 0.1                                  # from above
		_: offs = fwd * 0.6 + Vector3.UP * 0.15   # from the front
	_ccam.global_position = look_at_p + offs
	_ccam.look_at(look_at_p, Vector3.UP)
	_ccam.make_current()


var _gv_nodes: Array = []

## Orthographic side / top view of the weapon with a ruler in weapon space (z = along the barrel, y = up, x = right), 10 cm ticks.
func _gunview(mode: int) -> void:
	for n in _gv_nodes: n.queue_free()
	_gv_nodes.clear()
	if mode < 0:
		if cam != null: cam.make_current()
		return
	var rig := weapons.get("_rig") as Node3D
	if _ccam == null:
		_ccam = Camera3D.new(); add_child(_ccam)
	var rb := rig.global_basis.orthonormalized()
	var sc: float = rig.global_basis.get_scale().x
	var c := rig.global_position
	for iz in range(-6, 7):
		for iy in range(-3, 4):
			var l := Label3D.new()
			l.text = "%d,%d" % [iz * 10, iy * 10] if mode == 0 else "%d,%d" % [iz * 10, iy * 10]
			l.font_size = 18; l.pixel_size = 0.0016; l.no_depth_test = true; l.modulate = Color(1, 0.2, 0.2) if iy != 0 else Color(1, 1, 0)
			l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			var lp := Vector3(0.0, iy * 0.1, iz * 0.1) if mode == 0 else Vector3(iy * 0.1, 0.0, iz * 0.1)
			add_child(l); l.global_position = c + rb * lp * sc
			_gv_nodes.append(l)
	_ccam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_ccam.size = 1.1
	_ccam.near = 0.05; _ccam.far = 10.0
	var look := c + rb * Vector3(0, 0, 0.1) * sc
	if mode == 0:
		_ccam.global_position = look + rb.x * 2.0
		_ccam.look_at(look, rb.y)
	else:
		_ccam.global_position = look + rb.y * 2.0
		_ccam.look_at(look, -rb.z)
	_ccam.make_current()


func _shot(nm: String) -> void:
	var img := get_viewport().get_texture().get_image()
	if img != null:
		img.save_png("%s/%s.png" % [out_dir, nm])


func _finish() -> void:
	var f := FileAccess.open(out_dir + "/report.txt", FileAccess.WRITE)
	f.store_string("\n".join(log_lines))
	f.close()
	get_tree().quit()
