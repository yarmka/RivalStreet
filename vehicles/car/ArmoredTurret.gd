extends Node3D
## رشاش المدرعة (armored): يدور 360 درجة. مؤشر في منتصف الشاشة يلقط أقرب مخلوق / سيارة لوحده.
## زر التصويب (c_aim): ضغطة = المدفع يلف على الهدف (أو على منتصف الشاشة)، ضغطة ثانية = يحنّ شوي ثم يطلق (طلقات برتقالية مضيئة)،
## ضغطة ثالثة = يوقف الإطلاق. ضغطة طويلة (0.6 ث) = يرجع الرشاش لوضعه. كيبورد: T.
## الطلقات = HeliBullet (برتقالي) وتنرسل للباقين عبر LanNet.send_heli_gun.

const HeliBullet = preload("res://weapons/HeliBullet.gd")
const HeliGun = preload("res://vehicles/helicopter/HeliGun.gd")

enum M { STOW, AIM, FIRE }

const YAW_POS := Vector3(0.0, 2.366, -0.632)      # glb space: pivots of the roof mount
const PITCH_POS := Vector3(0.014, 2.838, -0.249)
const MUZZLE_POS := Vector3(0.014, 2.833, 1.012)
const YAW_RATE := 2.61799
const PITCH_RATE := 1.39626
const PITCH_MIN := -0.383972
const PITCH_MAX := 1.134464
const RATE := 9.0
const SPIN_UP := 0.6
const ALIGN := 0.052360
const HOLD_STOW := 0.6
const RANGE := 180.0
const ACQ_FRAC := 0.18
const SCAN := 0.1
const HIDDEN_GRACE := 1.5
const MASK := 1 | 2 | 128
const GROUPS := ["npc", "remote_player", "traffic_cars", "cars", "helicopters", "heli_puppets"]
const NPC_NAMES := {1: "REMY", 2: "CH31", 3: "CH07", 4: "CH41"}
static var SND_START: AudioStream = (load("res://audio/minigun/minigun_start.ogg") if ResourceLoader.exists("res://audio/minigun/minigun_start.ogg") else null)
static var SND_LOOP: AudioStream = (load("res://audio/minigun/minigun_loop.ogg") if ResourceLoader.exists("res://audio/minigun/minigun_loop.ogg") else null)
static var SND_END: AudioStream = (load("res://audio/minigun/minigun_end.ogg") if ResourceLoader.exists("res://audio/minigun/minigun_end.ogg") else null)
const AMBER := Color(1.0, 0.62, 0.12)
const HOT := Color(1.0, 0.32, 0.08)

var car: Node3D
var mode: int = M.STOW
var yaw := 0.0
var pitch := 0.0
var _yaw_node: Node3D
var _pitch_node: Node3D
var _muzzle: Node3D
var _ok := false
var _view_hidden := false
var _rem_yaw := 0.0
var _rem_pitch := 0.0
var _rem_fire := false
var _spin := 0.0
var _cool := 0.0
var _hold := 0.0
var _was_held := false
var _scan := 0.0
var _tnode: Node3D
var _toff := Vector3.ZERO
var _tpos := Vector3.ZERO
var _tvel := Vector3.ZERO
var _tname := ""
var _tclass := ""
var _hid := 0.0
var _out := 0.0
var _aim_pt := Vector3.ZERO
var _hud: Control
var _layer: CanvasLayer
var _bx := Vector2.ZERO
var _bsize := 40.0
var _snd := 0
var _p_start: AudioStreamPlayer3D
var _p_loop: AudioStreamPlayer3D
var _p_end: AudioStreamPlayer3D


func _ready() -> void:
	var model := car.get("_model") as Node3D
	if model == null:
		return
	var body := model.find_child("MG_Body", true, false) as Node3D
	var barrel := model.find_child("MG_Barrel", true, false) as Node3D
	if body == null or barrel == null:
		push_warning("ArmoredTurret: MG_* nodes not found")
		return
	var par := body.get_parent() as Node3D
	_yaw_node = Node3D.new()
	_yaw_node.name = "MG_Yaw"
	par.add_child(_yaw_node)
	_yaw_node.position = YAW_POS
	for nm in ["MG_Shield", "MG_Sight"]:
		var n := model.find_child(nm, true, false) as Node3D
		if n != null:
			n.reparent(_yaw_node, true)
	_pitch_node = Node3D.new()
	_pitch_node.name = "MG_Pitch"
	_yaw_node.add_child(_pitch_node)
	_pitch_node.position = PITCH_POS - YAW_POS
	body.reparent(_pitch_node, true)
	barrel.reparent(_pitch_node, true)
	_muzzle = Node3D.new()
	_pitch_node.add_child(_muzzle)
	_muzzle.position = MUZZLE_POS - PITCH_POS
	_p_start = _player(SND_START)
	_p_loop = _player(SND_LOOP)
	_p_end = _player(SND_END)
	if SND_LOOP is AudioStreamOggVorbis:
		var lp: AudioStreamOggVorbis = SND_LOOP.duplicate()
		lp.loop = true
		_p_loop.stream = lp
	_ok = true


func _player(st: AudioStream) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.stream = st
	p.bus = "SFX" if AudioServer.get_bus_index("SFX") != -1 else "Master"
	p.volume_db = 2.0
	p.unit_size = 14.0
	p.max_distance = 400.0
	_muzzle.add_child(p)
	return p


func _tc() -> Node:
	return car.call("_tc") if car != null else null


func _is_local() -> bool:
	return car != null and bool(car.call("turret_ready"))


func stow() -> void:
	mode = M.STOW
	_clear()


func net_state() -> Array:
	return [yaw, pitch, mode]


## gun view: the camera sits at the muzzle, so the gun is not drawn on this device
func set_view_hidden(h: bool) -> void:
	_view_hidden = h
	if _ok:
		_yaw_node.visible = not h


## camera point of the gun view: at the muzzle, turned with the camera yaw (height fixed: looking down never sinks into the roof)
func view_anchor(cam_yaw: float) -> Vector3:
	if not _ok:
		return car.global_position + Vector3.UP * 3.0
	var par := _yaw_node.get_parent() as Node3D
	var pivot := par.to_global(Vector3(YAW_POS.x, PITCH_POS.y + 0.08, YAW_POS.z))
	var reach := (MUZZLE_POS.z - YAW_POS.z) * par.global_transform.basis.get_scale().z
	return pivot + Vector3(-sin(cam_yaw), 0.0, -cos(cam_yaw)) * reach


func net_set(y: float, p: float, m: int) -> void:
	_rem_yaw = y
	_rem_pitch = p
	_rem_fire = m == M.FIRE


func _clear() -> void:
	_tnode = null
	_tname = ""
	_tclass = ""
	_hid = 0.0
	_out = 0.0


func _process(delta: float) -> void:
	if not _ok:
		return
	var mine := bool(car.get("gunner_local"))
	if not mine and (bool(car.get("_remote")) or int(car.get("_gunner_peer")) != 0):   # somebody else works the gun (remote driver, or a gunner beside me)
		mode = M.STOW
		yaw = lerp_angle(yaw, _rem_yaw, 1.0 - exp(-12.0 * delta))
		pitch = lerpf(pitch, _rem_pitch, 1.0 - exp(-12.0 * delta))
		_apply()
		_sound(_rem_fire and car.visible)
		_hide_hud()
		return
	var local := _is_local()
	if not local:
		if mode != M.STOW:
			stow()
		_sound(false)
		_goto(0.0, 0.0, delta * 0.6)
		_hide_hud()
		return
	_poll_aim_button(delta)
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	_scan -= delta
	_track(cam, delta)
	if mode == M.STOW:
		_goto(0.0, 0.0, delta * 0.8)
	else:
		_aim_point(cam)
		var dir := (_aim_pt - _pitch_node.global_position)
		if dir.length() < 3.0:
			dir = -cam.global_transform.basis.z
		var cb: Basis = (car.global_transform.basis).orthonormalized()
		var l := cb.inverse() * dir.normalized()
		_goto(atan2(l.x, l.z), asin(clampf(l.y, -1.0, 1.0)), delta)
	_fire(delta)
	_draw_state(cam)


func _goto(ty: float, tp: float, k: float) -> void:
	var dt := k if k < 0.2 else 0.016
	yaw += clampf(angle_difference(yaw, ty), -YAW_RATE * dt, YAW_RATE * dt)
	pitch += clampf(clampf(tp, PITCH_MIN, PITCH_MAX) - pitch, -PITCH_RATE * dt, PITCH_RATE * dt)
	yaw = wrapf(yaw, -PI, PI)
	_apply()


func _apply() -> void:
	_yaw_node.rotation.y = yaw
	_pitch_node.rotation.x = -pitch


func _poll_aim_button(delta: float) -> void:
	var t := _tc()
	var held: bool = (t != null and bool(t.call("car_is_held", "c_aim"))) or Input.is_physical_key_pressed(KEY_T)
	if held:
		_hold += delta
	elif _was_held:
		if _hold >= HOLD_STOW:
			stow()
		else:
			match mode:
				M.STOW:
					mode = M.AIM
				M.AIM:
					mode = M.FIRE
					_spin = 0.0
				_:
					mode = M.AIM
		_hold = 0.0
	else:
		_hold = 0.0
	_was_held = held
	if t != null:
		t.set("car_aim_state", mode)


func _aim_point(cam: Camera3D) -> void:
	if _tnode != null:
		var d := cam.global_position.distance_to(_tpos)
		_aim_pt = _tpos + _tvel * clampf(d / HeliBullet.SPEED, 0.0, 1.5)
		return
	var o := cam.global_position
	var f := -cam.global_transform.basis.z
	var q := PhysicsRayQueryParameters3D.create(o, o + f * 400.0, MASK)
	q.exclude = car.call("_ex")
	var h := get_world_3d().direct_space_state.intersect_ray(q)
	_aim_pt = h["position"] if not h.is_empty() else o + f * 400.0


# ───────────── target lock ─────────────
func _off(n: Node) -> Vector3:
	if n.is_in_group("helicopters") or n.is_in_group("heli_puppets"):
		return Vector3(0.0, 1.4, 0.0)
	if n.is_in_group("cars") or n.is_in_group("traffic_cars"):
		return Vector3(0.0, 0.9, 0.0)
	return Vector3(0.0, 1.0, 0.0)


func _info(n: Node) -> Array:
	if n.is_in_group("remote_player"):
		var pn := String(n.get_meta("pname", ""))
		return [pn if pn != "" else "PLAYER", "PLAYER"]
	if n.is_in_group("npc"):
		var id := int(n.get("npc_id")) if n.get("npc_id") != null else 0
		return ["NPC - " + String(NPC_NAMES.get(id, "%02d" % id)), "NPC"]
	if n.is_in_group("traffic_cars"):
		var cid := String(n.get("car_id")) if n.get("car_id") != null else ""
		var lab := String((TrafficCarCatalog.CARS.get(cid, {}) as Dictionary).get("label", cid if cid != "" else "CAR"))
		return [lab.to_upper(), "VEHICLE"]
	if n.is_in_group("helicopters") or n.is_in_group("heli_puppets"):
		return ["HELICOPTER", "AIRCRAFT"]
	if n.is_in_group("cars"):
		return ["VEHICLE", "VEHICLE"]
	return [String(n.name).to_upper(), "TARGET"]


func _root(o: Object) -> Node3D:
	var n := o as Node
	while n != null:
		if n is Node3D and (n.is_in_group("npc") or n.is_in_group("remote_player") or n.is_in_group("cars") or n.is_in_group("traffic_cars") or n.is_in_group("helicopters") or n.is_in_group("heli_puppets") or n.is_in_group("npc_corpse")):
			return n as Node3D
		n = n.get_parent()
	return null


func _los(cam: Camera3D, n: Node3D, p: Vector3) -> bool:
	var o := cam.global_position
	var q := PhysicsRayQueryParameters3D.create(o, p, MASK)
	q.exclude = car.call("_ex")
	var h := get_world_3d().direct_space_state.intersect_ray(q)
	if h.is_empty():
		return true
	var c := h["collider"] as Node
	if c == null or c == n or n.is_ancestor_of(c) or _root(c) == n:
		return true
	return o.distance_to(h["position"]) > o.distance_to(p) - 1.2


func _alive(n: Node3D) -> bool:
	if n == null or not is_instance_valid(n) or not n.is_inside_tree() or not n.is_visible_in_tree():
		return false
	if n.is_in_group("npc_corpse") or (n.has_method("is_dead") and bool(n.call("is_dead"))):
		return false
	return true


func _track(cam: Camera3D, delta: float) -> void:
	var tc := _tc()
	if tc != null and not bool(tc.call("car_setting_on", "armor_autotrack")):   # car settings: auto-tracking off, no target lock at all (the gun follows the camera aim point)
		if _tnode != null:
			_clear()
		return
	if _tnode != null:
		if not _alive(_tnode):
			_clear()
		else:
			var p := _tnode.to_global(_toff)
			if p.distance_to(_tpos) > 8.0:
				_tvel = Vector3.ZERO
			else:
				_tvel = _tvel.lerp((p - _tpos) / maxf(delta, 0.001), 1.0 - exp(-8.0 * delta))
			_tpos = p
	if _scan > 0.0:
		return
	_scan = SCAN
	var space := get_world_3d().direct_space_state
	if _tnode != null:
		var vp := cam.get_viewport().get_visible_rect().size
		var inside := not cam.is_position_behind(_tpos) and Rect2(vp * 0.03, vp * 0.94).has_point(cam.unproject_position(_tpos))
		if cam.global_position.distance_to(_tpos) > RANGE * 1.2 or (mode == M.STOW and not inside):
			_out += SCAN
			if _out > 0.3:
				_clear()
				return
		else:
			_out = 0.0
		if _los(cam, _tnode, _tpos):
			_hid = 0.0
		else:
			_hid += SCAN
			if _hid > HIDDEN_GRACE:
				_clear()
		return
	var vp2 := cam.get_viewport().get_visible_rect().size
	var centre := vp2 * 0.5
	var best: Node3D = null
	var best_d := vp2.y * ACQ_FRAC
	var seen := {}
	for g in GROUPS:
		for o in get_tree().get_nodes_in_group(g):
			var n := o as Node3D
			if n == null or seen.has(n) or n == car:
				continue
			if n.has_meta("car_clip") and n.global_position.distance_to(car.global_position) < 5.0:   # my own crew
				continue
			seen[n] = true
			if not _alive(n):
				continue
			var wp := n.to_global(_off(n))
			if cam.global_position.distance_to(wp) > RANGE or cam.is_position_behind(wp):
				continue
			var d := cam.unproject_position(wp).distance_to(centre)
			if d >= best_d or not _los(cam, n, wp):
				continue
			best = n
			best_d = d
	if best != null:
		var info := _info(best)
		_tnode = best
		_toff = _off(best)
		_tpos = best.to_global(_toff)
		_tvel = Vector3.ZERO
		_tname = String(info[0])
		_tclass = String(info[1])
		_hid = 0.0
		_out = 0.0


# ───────────── fire ─────────────
func _fire(delta: float) -> void:
	_cool = maxf(_cool - delta, 0.0)
	var on := mode == M.FIRE
	if on:
		_spin += delta
	else:
		_spin = 0.0
	_sound(on)
	if not on or _spin < SPIN_UP or _cool > 0.0:
		return
	var dir := _muzzle.global_transform.basis.z.normalized()
	var want := _aim_pt - _muzzle.global_position
	if want.length() > 1.0 and dir.angle_to(want.normalized()) > ALIGN * 4.0:
		return   # the barrel is still swinging to the target
	_cool = 1.0 / RATE
	var from := _muzzle.global_position
	var root := get_tree().current_scene
	if root == null:
		return
	var peer := multiplayer.get_unique_id() if multiplayer.multiplayer_peer != null else 0
	HeliBullet.spawn(root, from, dir, car.call("_ex"), true, peer, true)
	if not _view_hidden:
		HeliGun.flash(root, from, dir)
	var lan := get_tree().get_first_node_in_group("lan_net")
	if lan != null and lan.has_method("send_heli_gun"):
		lan.call("send_heli_gun", from, dir)


func _sound(want: bool) -> void:
	if want:
		if _snd == 0:
			_p_end.stop()
			_p_loop.volume_db = 2.0
			if _rem_fire and bool(car.get("_remote")):
				_snd = 2
				_p_loop.play()
			else:
				_snd = 1
				_p_start.play()
		elif _snd == 1 and ((_p_start.playing and _p_start.get_playback_position() >= (SND_START.get_length() if SND_START != null else 0.0) - 0.04) or not _p_start.playing):
			_snd = 2
			_p_loop.play()
	elif _snd != 0:
		var was := _snd == 2 or (_p_start.playing and _p_start.get_playback_position() > SPIN_UP)
		_snd = 0
		_p_start.stop()
		if _p_loop.playing:
			var tw := create_tween()
			tw.tween_property(_p_loop, "volume_db", -40.0, 0.05)
			tw.tween_callback(_p_loop.stop)
		if was:
			_p_end.play()


# ───────────── reticle HUD ─────────────
func _hide_hud() -> void:
	if _layer != null:
		_layer.visible = false


func _draw_state(cam: Camera3D) -> void:
	if _layer == null:
		_layer = CanvasLayer.new()
		_layer.layer = 4
		add_child(_layer)
		_hud = Control.new()
		_hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_layer.add_child(_hud)
		_hud.draw.connect(_paint)
	_layer.visible = true
	_hud.queue_redraw()


func _paint() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or _hud == null:
		return
	var vp := _hud.size
	var c := vp * 0.5
	var s := vp.y / 720.0
	var t := Time.get_ticks_msec() / 1000.0
	var locked := _tnode != null
	var col := Color(1, 1, 1, 0.85)
	if mode == M.FIRE:
		col = HOT.lerp(AMBER, 0.5 + 0.5 * sin(t * 18.0))
	elif locked or mode == M.AIM:
		col = AMBER
	var dark := Color(0, 0, 0, 0.55)
	_hud.draw_circle(c, 4.0 * s, dark)
	_hud.draw_circle(c, 2.4 * s, col)
	for i in 4:
		var a0 := float(i) * PI * 0.5 + PI * 0.25 - 0.45
		_hud.draw_arc(c, 24.0 * s, a0, a0 + 0.9, 12, dark, 4.0 * s, true)
		_hud.draw_arc(c, 24.0 * s, a0, a0 + 0.9, 12, col, 2.0 * s, true)
		var d := Vector2(cos(float(i) * PI * 0.5), sin(float(i) * PI * 0.5))
		_hud.draw_line(c + d * 30.0 * s, c + d * 38.0 * s, col, 2.0 * s, true)
	if mode == M.FIRE and _spin < SPIN_UP:
		_hud.draw_arc(c, 46.0 * s, -PI * 0.5, -PI * 0.5 + TAU * (_spin / SPIN_UP), 40, HOT, 3.0 * s, true)
	if _hold > 0.15:
		_hud.draw_arc(c, 54.0 * s, -PI * 0.5, -PI * 0.5 + TAU * clampf(_hold / HOLD_STOW, 0.0, 1.0), 40, Color(1, 1, 1, 0.8), 3.0 * s, true)
	var font := ThemeDB.fallback_font
	var label := "FIRING" if mode == M.FIRE else ("AIM" if mode == M.AIM else ("LOCKED" if locked else ""))
	if label != "":
		_hud.draw_string(font, c + Vector2(-40.0 * s, 70.0 * s), label, HORIZONTAL_ALIGNMENT_CENTER, 80.0 * s, int(13.0 * s), col)
	if mode != M.STOW and _muzzle != null:   # where the barrel really points
		var gp := _muzzle.global_position + _muzzle.global_transform.basis.z * 120.0
		if not cam.is_position_behind(gp):
			var sp := cam.unproject_position(gp)
			_hud.draw_arc(sp, 9.0 * s, 0.0, TAU, 24, col, 2.0 * s, true)
			_hud.draw_circle(sp, 1.8 * s, col)
	if locked and _alive(_tnode) and not cam.is_position_behind(_tpos):
		var sp2 := cam.unproject_position(_tpos)
		var side := cam.unproject_position(_tpos + cam.global_transform.basis.x * 1.3).distance_to(sp2)
		_bx = _bx.lerp(sp2, 0.35) if _bx != Vector2.ZERO else sp2
		_bsize = lerpf(_bsize, clampf(side, 20.0 * s, 130.0 * s), 0.3)
		var h := _bsize
		var L := h * 0.45
		for sx in [-1.0, 1.0]:
			for sy in [-1.0, 1.0]:
				var corner := _bx + Vector2(sx * h, sy * h)
				_hud.draw_line(corner, corner - Vector2(sx * L, 0.0), col, 2.5 * s, true)
				_hud.draw_line(corner, corner - Vector2(0.0, sy * L), col, 2.5 * s, true)
		var dist := cam.global_position.distance_to(_tpos)
		_hud.draw_string(font, _bx + Vector2(-h, -h - 8.0 * s), _tname, HORIZONTAL_ALIGNMENT_LEFT, -1.0, int(13.0 * s), col)
		_hud.draw_string(font, _bx + Vector2(-h, h + 18.0 * s), "%d m  %s" % [int(dist), _tclass], HORIZONTAL_ALIGNMENT_LEFT, -1.0, int(12.0 * s), col)
	else:
		_bx = Vector2.ZERO
