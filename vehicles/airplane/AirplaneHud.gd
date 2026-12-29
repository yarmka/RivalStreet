extends CanvasLayer
## Boeing 747 - SECTION 4b: the pilot's touch HUD (drawn by code, reference screen 1600 x 720, scaled to the real screen). Created by AirplaneSeat while seated.
##
## Left (bottom): control stick (pitch + roll, with expo), rudder bar (yaw, spring back).
## Right:  throttle lever (stays where you leave it) + 2x4 button grid: BRAKE (hold), REV (toggle: reverse thrust / go backwards) / GEAR, FLAPS / CAM, LIGHT / EXIT, SYS.
##         SYS opens the systems panel (next to the grid, closed by default so the screen stays clear): STAB (fly-by-wire assist), INV (invert pitch)
##         and three autopilot rows (AP ALT / AP HDG / AP SPD, each with its - / + target: altitude 100 m, heading 5 deg, speed 10 km/h).
## Left (top): artificial horizon, speed, altitude, vertical speed, heading, gear / flaps state, warnings (STALL, GEAR, SINK RATE).
## LAYOUT: every widget is a rect anchored to the safe area; HudLayout.resolve() pushes overlapping rects apart (priority: stick, rudder, lever, grid,
## systems panel, instruments) and keeps them out of the normal touch HUD's buttons, so nothing can cover another control on any screen shape.
## It is a "touch_blockers" member: the normal touch HUD ignores touches that land on one of these widgets.

const HudLayout = preload("res://ui/HudLayout.gd")

var plane
var seat

var _c: Control
var _adi: Control
var _u := 1.0
var _size := Vector2(1600, 720)
var _sf := Rect2(0, 0, 1600, 720)   # safe area (screen px)
var _R := {}                        # widget id -> Rect2 (screen px), rebuilt by _fit()
var _touch := {}               # finger index -> widget id
var _stick := Vector2.ZERO     # x = roll (+ right), y = pitch (+ nose down), -1..1
var _rud := 0.0
var _lever := 0.0
var _lever_drag := false
var _invert := false
var _rev_on := false           # REV is a toggle: reverse thrust stays on until tapped again (or the lever is moved / the plane leaves the ground)
var _sys_open := false
var _held := {}                # hold buttons currently pressed (id -> true)
var _blink := 0.0
var _font: Font


func _ready() -> void:
	layer = 20
	add_to_group("touch_blockers")
	_font = ThemeDB.fallback_font
	_c = Control.new()
	_c.set_anchors_preset(Control.PRESET_FULL_RECT)
	_c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_c.draw.connect(_draw_hud)
	add_child(_c)
	_adi = Control.new()
	_adi.clip_contents = true
	_adi.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_adi.draw.connect(_draw_adi)
	_c.add_child(_adi)
	_lever = plane.throttle
	_fit()


func _exit_tree() -> void:
	if plane != null and is_instance_valid(plane):
		plane.set_controls(0.0, 0.0, 0.0, 0.0, 0.0)


# ───────────────────────────────────────────── layout (reference px -> screen, anchored to the safe area) ─────────────────────────────────────────────

const BTN_W := 96.0
const BTN_H := 60.0
const BTN_GAP := 10.0
# main grid: id, label, column (0 = rightmost), row (0 = bottom)
const BUTTONS: Array = [
	["brake", "BRAKE", 0, 0], ["rev", "REV", 1, 0],
	["gear", "GEAR", 0, 1], ["flaps", "FLAPS", 1, 1],
	["cam", "CAM", 0, 2], ["lights", "LIGHT", 1, 2],
	["exit", "EXIT", 0, 3], ["sys", "SYS", 1, 3],
]
# systems panel: row 0 = STAB | INV, rows 1..3 = autopilot (toggle id, label, index of the AP_BOXES entry)
const SYS_AP: Array = [["ap_alt", "AP ALT", 0], ["ap_hdg", "AP HDG", 1], ["ap_spd", "AP SPD", 2]]
const AP_BOXES: Array = [["alt", "ALT m"], ["hdg", "HDG"], ["spd", "SPD km/h"]]
const ORDER: Array = ["stick", "rud", "lever", "grid", "sys", "inst"]


func _fit() -> void:
	_size = get_viewport().get_visible_rect().size
	_u = _size.y / 720.0
	_sf = HudLayout.safe_rect(get_viewport())
	var u := _u
	var rects := {}
	# left: stick (round, drawn as its bounding square) + rudder bar below it
	var sc := Vector2(_sf.position.x + 185.0 * u, _sf.end.y - 195.0 * u)
	var sr := 105.0 * u
	rects["stick"] = Rect2(sc - Vector2(sr, sr), Vector2(sr, sr) * 2.0)
	rects["rud"] = Rect2(_sf.position.x + 60.0 * u, _sf.end.y - 50.0 * u, 250.0 * u, 34.0 * u)
	# right: throttle lever + the button grid (2 columns x 4 rows)
	rects["lever"] = Rect2(_sf.end.x - 100.0 * u, _sf.end.y - 500.0 * u, 60.0 * u, 300.0 * u)
	var gw: float = (BTN_W * 2.0 + BTN_GAP) * u
	var gh: float = (BTN_H * 4.0 + BTN_GAP * 3.0) * u
	rects["grid"] = Rect2(_sf.end.x - 120.0 * u - gw, _sf.end.y - 16.0 * u - gh, gw, gh)
	# systems panel (only while open) just left of the grid
	if _sys_open:
		rects["sys"] = Rect2(rects["grid"].position.x - 10.0 * u - 300.0 * u, _sf.end.y - 16.0 * u - gh - 16.0 * u, 300.0 * u, gh + 16.0 * u)
	# centre top: horizon + speed / altitude tapes + heading box + warning line (one group: moves as a whole if something is in its way)
	var iw: float = (95.0 + 10.0 + 140.0) * 2.0 * u
	rects["inst"] = Rect2(_sf.position.x + 12.0 * u, _sf.position.y + 96.0 * u, iw, 292.0 * u)   # LEFT side: nothing covers the screen centre
	var order: Array = ORDER.duplicate()
	if not _sys_open:
		order.erase("sys")
	HudLayout.resolve(rects, order, _sf, 8.0 * u, HudLayout.touch_hud_rects(get_tree()))
	_R = rects


func _stick_c() -> Vector2:
	return (_R["stick"] as Rect2).get_center()


func _stick_r() -> float:
	return (_R["stick"] as Rect2).size.x * 0.5


func _rud_rect() -> Rect2:
	return _R["rud"]


func _lever_rect() -> Rect2:
	return _R["lever"]


func _btn_rect(col: int, row: int) -> Rect2:
	var g: Rect2 = _R["grid"]
	var x := g.end.x - (float(col) + 1.0) * BTN_W * _u - float(col) * BTN_GAP * _u
	var y := g.end.y - (float(row) + 1.0) * BTN_H * _u - float(row) * BTN_GAP * _u
	return Rect2(x, y, BTN_W * _u, BTN_H * _u)


## Rect of a systems-panel row (0..3), inside the panel padding.
func _sys_row(i: int) -> Rect2:
	var p: Rect2 = _R["sys"]
	var pad := 8.0 * _u
	var rh: float = (p.size.y - pad * 2.0 - BTN_GAP * _u * 3.0) / 4.0
	return Rect2(p.position.x + pad, p.position.y + pad + float(i) * (rh + BTN_GAP * _u), p.size.x - pad * 2.0, rh)


func _sys_stab_rect() -> Rect2:
	var r := _sys_row(0)
	return Rect2(r.position, Vector2((r.size.x - 8.0 * _u) * 0.5, r.size.y))


func _sys_inv_rect() -> Rect2:
	var r := _sys_row(0)
	var w := (r.size.x - 8.0 * _u) * 0.5
	return Rect2(r.position + Vector2(w + 8.0 * _u, 0.0), Vector2(w, r.size.y))


func _ap_toggle(i: int) -> Rect2:
	var r := _sys_row(i + 1)
	return Rect2(r.position, Vector2(96.0 * _u, r.size.y))


func _ap_rect(i: int) -> Rect2:      # the value box (with its - and + halves)
	var r := _sys_row(i + 1)
	var x := r.position.x + 102.0 * _u
	return Rect2(x, r.position.y, r.end.x - x, r.size.y)


func _ap_minus(i: int) -> Rect2:
	var r := _ap_rect(i)
	return Rect2(r.position, Vector2(r.size.x * 0.26, r.size.y))


func _ap_plus(i: int) -> Rect2:
	var r := _ap_rect(i)
	return Rect2(r.position + Vector2(r.size.x * 0.74, 0.0), Vector2(r.size.x * 0.26, r.size.y))


func _adi_rect() -> Rect2:
	var g: Rect2 = _R["inst"]
	var s := 190.0 * _u
	return Rect2(g.position.x + g.size.x * 0.5 - s * 0.5, g.position.y + 72.0 * _u, s, s)


func _hit(pos: Vector2) -> String:
	for b in BUTTONS:
		if _btn_rect(int(b[2]), int(b[3])).has_point(pos):
			return String(b[0])
	if _sys_open:
		if _sys_stab_rect().has_point(pos):
			return "stab"
		if _sys_inv_rect().has_point(pos):
			return "inv"
		for i in 3:
			if _ap_toggle(i).has_point(pos):
				return String(SYS_AP[i][0])
			if _ap_minus(i).has_point(pos):
				return "apm%d" % i
			if _ap_plus(i).has_point(pos):
				return "app%d" % i
		if (_R["sys"] as Rect2).has_point(pos):
			return "sys_panel"   # the panel's empty part eats the touch (nothing under it gets pressed)
	if pos.distance_to(_stick_c()) <= _stick_r() * 1.2:
		return "stick"
	if _rud_rect().grow(14.0 * _u).has_point(pos):
		return "rud"
	if _lever_rect().grow(16.0 * _u).has_point(pos):
		return "lever"
	return ""


## The normal touch HUD asks every blocker whether a new touch belongs to it.
func owns_touch(pos: Vector2) -> bool:
	_fit()
	return _hit(pos) != ""


# ───────────────────────────────────────────── touch ─────────────────────────────────────────────

func _input(event: InputEvent) -> void:
	if plane == null:
		return
	if event is InputEventScreenTouch:
		var t := event as InputEventScreenTouch
		if t.pressed:
			_fit()
			var id := _hit(t.position)
			if id == "":
				return
			_touch[t.index] = id
			_down(id, t.position)
			get_viewport().set_input_as_handled()
		elif _touch.has(t.index):
			_up(String(_touch[t.index]))
			_touch.erase(t.index)
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var d := event as InputEventScreenDrag
		if _touch.has(d.index):
			_move(String(_touch[d.index]), d.position)
			get_viewport().set_input_as_handled()


func _down(id: String, pos: Vector2) -> void:
	match id:
		"stick", "rud", "lever":
			_move(id, pos)
		"brake":
			_held[id] = true
		"rev":
			_rev_on = not _rev_on
			if _rev_on:
				_lever = 0.0
				plane.set_throttle(0.0)
				plane.ap_spd = false
		"lights":
			plane.lights = not plane.lights
		"gear":
			plane.toggle_gear()
		"flaps":
			if plane.flaps_auto:
				plane.set_flaps(0)
			elif plane.flaps_level >= 3:
				plane.flaps_auto = true
			else:
				plane.set_flaps(plane.flaps_level + 1)
		"stab":
			plane.assist = not plane.assist
		"ap_alt":
			plane.toggle_ap("alt")
		"ap_hdg":
			plane.toggle_ap("hdg")
		"ap_spd":
			plane.toggle_ap("spd")
		"cam":
			seat.cycle_camera()
		"exit":
			seat.request_exit()
		"inv":
			_invert = not _invert
		"sys":
			_sys_open = not _sys_open
		"sys_panel":
			pass
		_:
			if id.begins_with("apm") or id.begins_with("app"):
				_ap_step(int(id.substr(3)), 1.0 if id.begins_with("app") else -1.0)


func _up(id: String) -> void:
	match id:
		"stick":
			_stick = Vector2.ZERO
		"rud":
			_rud = 0.0
		"lever":
			_lever_drag = false
		"brake":
			_held.erase(id)


func _move(id: String, pos: Vector2) -> void:
	match id:
		"stick":
			var v := (pos - _stick_c()) / _stick_r()
			v = v.limit_length(1.0)
			_stick = v
		"rud":
			var r := _rud_rect()
			_rud = clampf((pos.x - (r.position.x + r.size.x * 0.5)) / (r.size.x * 0.5), -1.0, 1.0)
		"lever":
			var r := _lever_rect()
			_lever = clampf(1.0 - (pos.y - r.position.y) / r.size.y, 0.0, 1.0)
			_lever_drag = true
			_rev_on = false               # moving the lever by hand cancels reverse
			plane.set_throttle(_lever)
			plane.ap_spd = false          # moving the lever by hand switches the auto-throttle off


func _ap_step(i: int, dir: float) -> void:
	match i:
		0:
			plane.ap_alt_t = maxf(plane.ap_alt_t + dir * 100.0, 0.0)
		1:
			plane.ap_hdg_t = wrapf(plane.ap_hdg_t - dir * deg_to_rad(5.0), -PI, PI)   # + = clockwise = to the right = a smaller counter-clockwise angle
		2:
			plane.ap_spd_t = clampf(plane.ap_spd_t + dir * 10.0 / 3.6, 50.0, 300.0)


# ───────────────────────────────────────────── per frame ─────────────────────────────────────────────

func _process(delta: float) -> void:
	if plane == null or not is_instance_valid(plane):
		return
	_fit()
	_blink = fposmod(_blink + delta, 0.8)
	# the stick: cubic-ish expo (fine near the centre, full at the rim)
	var sx := signf(_stick.x) * (0.3 * absf(_stick.x) + 0.7 * _stick.x * _stick.x)
	var sy := signf(_stick.y) * (0.3 * absf(_stick.y) + 0.7 * _stick.y * _stick.y)
	if not _invert:
		sy = -sy                                       # finger up = stick forward = nose down (pitch + )
	if _rev_on and (not plane.on_ground() or plane.speed_kmh() > 250.0):
		_rev_on = false
	var thr_axis := -1.0 if _rev_on else 0.0
	plane.set_controls(sy, sx, _rud, thr_axis, 1.0 if _held.has("brake") else 0.0)
	if not _lever_drag:
		_lever = plane.throttle
	# the rudder bar returns to the centre when released (it is only held while a finger is on it: _up resets it)
	if seat != null:
		_c.queue_redraw()
		_adi.queue_redraw()
	var r := _adi_rect()
	_adi.position = r.position
	_adi.size = r.size


# ───────────────────────────────────────────── drawing ─────────────────────────────────────────────

const C_PANEL := Color(0.0, 0.0, 0.0, 0.48)          # same plain black 48 % as the normal touch HUD buttons
const C_PANEL_ON := Color(0.0, 0.0, 0.0, 0.70)       # pressed / active
const C_EDGE := Color(1.0, 1.0, 1.0, 0.12)
const C_ON := Color(0.86, 0.84, 0.83, 0.94)          # active ring / text: light grey (no green)
const C_WARN := Color(1.0, 0.72, 0.15, 1.0)
const C_BAD := Color(1.0, 0.25, 0.2, 1.0)            # only the STALL / GEAR / SINK RATE warning text stays red
const C_TXT := Color(0.86, 0.84, 0.83, 0.94)
const C_DIM := Color(0.86, 0.84, 0.83, 0.55)
const C_KNOB := Color(0.42, 0.40, 0.40, 0.75)        # stick / rudder / lever knob (the normal HUD's light grey)


func _txt(pos: Vector2, s: String, size: float, col: Color, w: float = -1.0, align: int = HORIZONTAL_ALIGNMENT_CENTER) -> void:
	_c.draw_string(_font, pos, s, align, w, int(size * _u), col)


func _box(r: Rect2, fill: Color, edge: Color, lw: float = 2.0, round_: bool = false) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = edge
	sb.set_border_width_all(int(maxf(lw * _u, 1.0)))
	sb.set_corner_radius_all(int((minf(r.size.x, r.size.y) * 0.5) if round_ else 12.0 * _u))
	sb.anti_aliasing = true
	_c.draw_style_box(sb, r)


func _draw_btn(r: Rect2, label: String, sub: String, on: bool) -> void:
	_box(r, C_PANEL_ON if on else C_PANEL, C_ON if on else C_EDGE, 2.0, true)
	_txt(r.position + Vector2(0, r.size.y * (0.44 if sub != "" else 0.62)), label, 18, C_TXT, r.size.x)
	if sub != "":
		_txt(r.position + Vector2(0, r.size.y * 0.82), sub, 15, C_ON if on else C_DIM, r.size.x)


func _draw_hud() -> void:
	if plane == null or not is_instance_valid(plane) or plane.chassis == null:
		return
	var ch: RigidBody3D = plane.chassis
	var b: Basis = ch.global_transform.basis
	var v: Vector3 = ch.linear_velocity
	var air := v.length()
	# stick
	var sc := _stick_c()
	var sr := _stick_r()
	_c.draw_circle(sc, sr, C_PANEL)
	_c.draw_arc(sc, sr, 0.0, TAU, 48, C_EDGE, 2.0 * _u)
	_c.draw_line(sc - Vector2(sr, 0), sc + Vector2(sr, 0), Color(1, 1, 1, 0.12), 1.5 * _u)
	_c.draw_line(sc - Vector2(0, sr), sc + Vector2(0, sr), Color(1, 1, 1, 0.15), 1.5 * _u)
	_c.draw_circle(sc + _stick * sr, 38.0 * _u, C_KNOB)
	_txt(sc + Vector2(0, -sr - 10.0 * _u), "PITCH / ROLL" + ("  (INV)" if _invert else ""), 17, C_DIM, 300.0 * _u)
	# rudder
	var rr := _rud_rect()
	_box(rr, C_PANEL, C_EDGE, 2.0, true)
	var cx := rr.position.x + rr.size.x * 0.5
	_c.draw_line(Vector2(cx, rr.position.y), Vector2(cx, rr.end.y), Color(1, 1, 1, 0.3), 2.0 * _u)
	_c.draw_circle(Vector2(cx + _rud * rr.size.x * 0.5, rr.position.y + rr.size.y * 0.5), 20.0 * _u, C_KNOB)
	_txt(Vector2(rr.position.x, rr.position.y - 8.0 * _u), "RUDDER", 16, C_DIM, rr.size.x)
	# throttle lever
	var lr := _lever_rect()
	_box(lr, C_PANEL, C_EDGE, 2.0, true)
	var ky := lr.end.y - _lever * lr.size.y
	_c.draw_rect(Rect2(lr.position.x + 6.0 * _u, ky, lr.size.x - 12.0 * _u, lr.end.y - ky - 4.0 * _u), Color(1, 1, 1, 0.16))
	_box(Rect2(lr.position.x - 8.0 * _u, ky - 16.0 * _u, lr.size.x + 16.0 * _u, 32.0 * _u), C_KNOB, C_ON, 2.0, true)
	_txt(Vector2(lr.position.x - 20.0 * _u, lr.position.y - 12.0 * _u), "THR %d%%" % int(round(_lever * 100.0)), 19, C_TXT, lr.size.x + 40.0 * _u)
	_txt(Vector2(lr.position.x - 20.0 * _u, lr.end.y + 20.0 * _u), "N1 %d%%" % int(round(plane.n1 * 100.0)), 16, C_DIM, lr.size.x + 40.0 * _u)
	# main button grid
	for bt in BUTTONS:
		var id := String(bt[0])
		var r := _btn_rect(int(bt[2]), int(bt[3]))
		var on := false
		var sub := ""
		match id:
			"brake":
				on = _held.has(id)
			"rev":
				on = _rev_on
				sub = "ON" if _rev_on else ""
			"lights":
				on = plane.lights
			"gear":
				on = plane.gear_target < 0.5
				sub = "DOWN" if plane.gear_pos < 0.05 else ("UP" if plane.gear_pos > 0.95 else "...")
			"flaps":
				on = plane.flaps_level > 0
				sub = ("A" if plane.flaps_auto else "M") + str(plane.flaps_level)
			"sys":
				on = _sys_open
				sub = "AP ON" if (plane.ap_alt or plane.ap_hdg or plane.ap_spd) else ""
		_draw_btn(r, String(bt[1]), sub, on)
	# systems panel (STAB, INV, autopilot rows)
	if _sys_open:
		_box(_R["sys"], Color(0.0, 0.0, 0.0, 0.62), C_EDGE)
		_draw_btn(_sys_stab_rect(), "STAB", "ON" if plane.assist else "OFF", plane.assist)
		_draw_btn(_sys_inv_rect(), "INV", "", _invert)
		var alt_t := int(plane.ap_alt_t)
		var hdg_t := int(fposmod(-rad_to_deg(plane.ap_hdg_t), 360.0))
		var spd_t := int(round(plane.ap_spd_t * 3.6))
		var vals := [str(alt_t), "%03d" % hdg_t, str(spd_t)]
		var ons := [plane.ap_alt, plane.ap_hdg, plane.ap_spd]
		for i in 3:
			_draw_btn(_ap_toggle(i), String(SYS_AP[i][1]), "", bool(ons[i]))
			var r := _ap_rect(i)
			_box(r, C_PANEL, C_ON if bool(ons[i]) else C_EDGE, 2.0, true)
			_txt(r.position + Vector2(0, r.size.y * 0.34), String(AP_BOXES[i][1]), 13, C_DIM, r.size.x)
			_txt(r.position + Vector2(0, r.size.y * 0.8), String(vals[i]), 24, C_ON if bool(ons[i]) else C_TXT, r.size.x)
			_txt(_ap_minus(i).position + Vector2(0, r.size.y * 0.68), "-", 30, C_TXT, _ap_minus(i).size.x)
			_txt(_ap_plus(i).position + Vector2(0, r.size.y * 0.68), "+", 30, C_TXT, _ap_plus(i).size.x)
	# instruments around the horizon
	var ar := _adi_rect()
	var mid := ar.position + ar.size * 0.5
	var alt := ch.global_position.y
	var kmh := int(round(air * 3.6))
	var tape_w := 140.0 * _u
	var spd_r := Rect2(ar.position.x - tape_w - 10.0 * _u, mid.y - 38.0 * _u, tape_w, 76.0 * _u)
	var alt_r := Rect2(ar.end.x + 10.0 * _u, mid.y - 38.0 * _u, tape_w, 76.0 * _u)
	_box(spd_r, C_PANEL, C_EDGE)
	_txt(spd_r.position + Vector2(0, spd_r.size.y * 0.36), "SPEED km/h", 14, C_DIM, spd_r.size.x)
	_txt(spd_r.position + Vector2(0, spd_r.size.y * 0.82), str(kmh), 32, C_TXT, spd_r.size.x)
	_box(alt_r, C_PANEL, C_EDGE)
	_txt(alt_r.position + Vector2(0, alt_r.size.y * 0.36), "ALT m  VS %+.0f" % v.y, 14, C_DIM, alt_r.size.x)
	_txt(alt_r.position + Vector2(0, alt_r.size.y * 0.82), str(int(round(alt))), 32, C_TXT, alt_r.size.x)
	var hr := Rect2(mid.x - 70.0 * _u, ar.position.y - 42.0 * _u, 140.0 * _u, 36.0 * _u)
	_box(hr, C_PANEL, C_EDGE)
	_txt(hr.position + Vector2(0, hr.size.y * 0.74), "HDG %03d" % int(plane.heading_deg()), 22, C_TXT, hr.size.x)
	# state line + warnings
	var vl: Vector3 = b.transposed() * v
	var aoa := atan2(-vl.y, -vl.z) if air > 10.0 else 0.0
	var agl: float = plane.height_above_ground()
	var warn := ""
	if air > 25.0 and not plane.on_ground() and aoa > plane.ALPHA_STALL + 0.04:
		warn = "STALL"
	elif plane.gear_pos > 0.5 and agl < 120.0 and air < 100.0 and not plane.on_ground():
		warn = "GEAR"
	elif agl < 150.0 and v.y < -9.0 and not plane.on_ground():
		warn = "SINK RATE"
	elif plane.wrecked:
		warn = "DESTROYED"
	var ym := ar.end.y + 22.0 * _u
	_txt(Vector2(mid.x - 200.0 * _u, ym), "AGL %d m   AOA %d" % [int(minf(agl, 9999.0)), int(rad_to_deg(aoa))], 17, C_DIM, 400.0 * _u)
	if warn != "" and (_blink < 0.5 or warn == "DESTROYED"):
		_txt(Vector2(mid.x - 200.0 * _u, ar.position.y - 50.0 * _u), warn, 30, C_BAD, 400.0 * _u)


func _draw_adi() -> void:
	if plane == null or not is_instance_valid(plane) or plane.chassis == null:
		return
	var b: Basis = plane.chassis.global_transform.basis
	var pitch := asin(clampf(-b.z.y, -1.0, 1.0))
	var bank := atan2(-b.x.y, b.y.y)
	var s := _adi.size
	var c := s * 0.5
	var ppr := s.y * 1.1                                   # pixels per radian of pitch
	_adi.draw_rect(Rect2(Vector2.ZERO, s), Color(0.0, 0.0, 0.0, 0.48))
	_adi.draw_set_transform(c, -bank, Vector2.ONE)
	var off := pitch * ppr
	_adi.draw_rect(Rect2(-s.x, -s.y * 2.0 + off, s.x * 2.0, s.y * 2.0), Color(0.55, 0.55, 0.56, 0.75))
	_adi.draw_rect(Rect2(-s.x, off, s.x * 2.0, s.y * 2.0), Color(0.16, 0.16, 0.17, 0.85))
	_adi.draw_line(Vector2(-s.x, off), Vector2(s.x, off), Color.WHITE, 2.0 * _u)
	for d in [-20, -10, 10, 20]:
		var y := off - deg_to_rad(float(d)) * ppr
		var hw := (34.0 if absi(d) == 10 else 50.0) * _u
		_adi.draw_line(Vector2(-hw, y), Vector2(hw, y), Color(1, 1, 1, 0.8), 1.5 * _u)
	_adi.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# fixed aircraft symbol + frame
	var w := 46.0 * _u
	_adi.draw_line(c + Vector2(-w * 1.6, 0), c + Vector2(-w * 0.5, 0), Color(0.95, 0.95, 0.95), 4.0 * _u)
	_adi.draw_line(c + Vector2(w * 0.5, 0), c + Vector2(w * 1.6, 0), Color(0.95, 0.95, 0.95), 4.0 * _u)
	_adi.draw_circle(c, 5.0 * _u, Color(0.95, 0.95, 0.95))
	_adi.draw_rect(Rect2(Vector2.ZERO, s), C_EDGE, false, 2.0 * _u)
