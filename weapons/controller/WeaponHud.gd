extends "res://weapons/controller/WeaponInput.gd"


# ───────────────────────────── الرسم ─────────────────────────────

func _draw_bullet_icon(c: Vector2, rad: float, col: Color) -> void:
	_hud.draw_set_transform(c, -PI * 0.25, Vector2.ONE * rad)
	_hud.draw_colored_polygon(PackedVector2Array([Vector2(-0.30, -0.14), Vector2(0.12, -0.14), Vector2(0.30, -0.10),
			Vector2(0.44, 0.0), Vector2(0.30, 0.10), Vector2(0.12, 0.14), Vector2(-0.30, 0.14)]), col)
	var lw := 0.045
	_hud.draw_line(Vector2(-0.40, -0.09), Vector2(-0.64, -0.09), col, lw, true)
	_hud.draw_line(Vector2(-0.40, 0.0), Vector2(-0.74, 0.0), col, lw, true)
	_hud.draw_line(Vector2(-0.40, 0.09), Vector2(-0.56, 0.09), col, lw, true)
	_hud.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_reload_icon(c: Vector2, rad: float, col: Color, s: float) -> void:
	for dx in [-0.17, 0.0, 0.17]:
		var x: float = dx
		var pts := PackedVector2Array([Vector2(x - 0.06, 0.24), Vector2(x - 0.06, -0.12), Vector2(x - 0.03, -0.20),
				Vector2(x, -0.25), Vector2(x + 0.03, -0.20), Vector2(x + 0.06, -0.12), Vector2(x + 0.06, 0.24)])
		for i in pts.size():
			pts[i] = c + pts[i] * rad
		_hud.draw_colored_polygon(pts, col)
	var r := rad * 0.62
	var a0 := 0.45
	var a1 := a0 + TAU * 0.80
	_hud.draw_arc(c, r, a0, a1, 40, col, 3.0 * s, true)
	var e := c + Vector2(cos(a1), sin(a1)) * r
	var t := Vector2(-sin(a1), cos(a1))
	var rd := Vector2(cos(a1), sin(a1))
	_hud.draw_colored_polygon(PackedVector2Array([e + t * rad * 0.16, e + rd * rad * 0.10, e - rd * rad * 0.10]), col)


func _draw_aim_icon(c: Vector2, rad: float, col: Color, s: float) -> void:
	_hud.draw_arc(c, rad * 0.52, 0.0, TAU, 40, col, 3.0 * s, true)
	for a in [0.0, PI * 0.5, PI, PI * 1.5]:
		var v := Vector2(cos(a), sin(a))
		_hud.draw_line(c + v * rad * 0.30, c + v * rad * 0.80, col, 3.0 * s, true)


func _draw_round_button(b: Array, kind: String, pressed: bool, s: float, al: float) -> void:
	var c := _bpos(b)
	var rad: float = float(b[1]) * s
	var fill := Color(0.20, 0.17, 0.16, 0.78) if pressed else Color(0.10, 0.09, 0.09, 0.58)
	fill.a *= al
	var ic := Color(0.86, 0.84, 0.83, 0.94 * al)
	_hud.draw_circle(c, rad, fill)
	_hud.draw_arc(c, rad - 1.0, 0.0, TAU, 64, Color(1, 1, 1, 0.10 * al), 2.0 * s, true)
	match kind:
		"fire":
			_hud.draw_arc(c, rad * 0.92, 0.0, TAU, 56, Color(ic.r, ic.g, ic.b, ic.a * 0.45), 2.0 * s, true)
			_draw_bullet_icon(c, rad, ic)
		"reload":
			_draw_reload_icon(c, rad, ic, s)
		"aim":
			_draw_aim_icon(c, rad, ic, s)


## RPG sight: ring with gaps, ticks, range marks, the distance to the aimed point and a reload ring.
## Every line has a dark outline under it so it stays readable on top of the dark launcher tube.
func _draw_rpg_reticle(p: Vector2, s: float, al: float) -> void:
	var red := _hit_flash > 0.0
	var col := Color(0.55, 1.0, 0.45, 0.97 * al)
	if _reloading:
		col = Color(1.0, 0.72, 0.15, 0.97 * al)
	if red:
		col = Color(1.0, 0.15, 0.1, 1.0)
	var sh := Color(0.0, 0.0, 0.0, 0.8 * al)
	var rad := 27.0 * s
	for k in 4:
		var a0 := float(k) * PI * 0.5 + 0.30
		var a1 := float(k + 1) * PI * 0.5 - 0.30
		_hud.draw_arc(p, rad, a0, a1, 14, sh, 5.2 * s, true)
		_hud.draw_arc(p, rad, a0, a1, 14, col, 2.4 * s, true)
	for v in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP]:
		var a: Vector2 = p + v * rad * 0.34
		var b: Vector2 = p + v * rad * 0.74
		_hud.draw_line(a, b, sh, 5.0 * s, true)
		_hud.draw_line(a, b, col, 2.2 * s, true)
	# range marks under the centre (like the PGO-7 scope)
	for i in 3:
		var y := p.y + (0.46 + float(i) * 0.26) * rad
		var hw := (0.34 - float(i) * 0.08) * rad
		_hud.draw_line(Vector2(p.x - hw, y), Vector2(p.x + hw, y), sh, 4.6 * s, true)
		_hud.draw_line(Vector2(p.x - hw, y), Vector2(p.x + hw, y), col, 2.0 * s, true)
	_hud.draw_circle(p, 4.4 * s, sh)
	_hud.draw_circle(p, 2.7 * s, col)
	# distance to the aimed point
	var rc := _aim_cast()
	var txt := "-- m"
	if not (rc["hit"] as Dictionary).is_empty():
		txt = "%d m" % int((rc["target"] - rc["o"]).length())
	var font := ThemeDB.fallback_font
	var fs := int(17.0 * s)
	var tp := p + Vector2(rad + 12.0 * s, 6.0 * s)
	_hud.draw_string(font, tp + Vector2(1.5, 1.5) * s, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, sh)
	_hud.draw_string(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	if _reloading:
		var prog := clampf(float(Time.get_ticks_msec() - _rpg_reload_t0) / (RPG_RELOAD_TIME * 1000.0), 0.0, 1.0)
		_hud.draw_arc(p, rad * 1.32, -PI * 0.5, -PI * 0.5 + TAU * prog, 40, sh, 5.0 * s, true)
		_hud.draw_arc(p, rad * 1.32, -PI * 0.5, -PI * 0.5 + TAU * prog, 40, col, 2.6 * s, true)


func _draw_hud() -> void:
	if not _hud_on:
		return
	var s := _ui_scale()
	var al := _alpha()
	var held := _touches.values()
	var act := "fire" if _aiming else "reload"
	if can_fire:
		_draw_round_button(BTN_ACT_R, act, held.has("fire") or held.has("reload"), s, al)
		_draw_round_button(BTN_ACT_L, act, held.has("fire") or held.has("reload"), s, al)
	_draw_round_button(BTN_AIM, "aim", _aiming, s, al)
	if _scope_e > 0.5 and weapon_id == "sniper":
		_draw_scope_controls(s, al)
	elif _ads_e > 0.5:
		pass   # first-person sights in the middle: only the weapon, no crosshair / ring
	elif _aiming and weapon_id == "rpg":
		_draw_rpg_reticle(_aim_screen(), s, al)
	elif _aiming and weapon_id == "shotgun":
		_draw_shotgun_ring(_aim_screen(), s, al)
	elif _aiming:
		# نقطة صغيرة فقط؛ تتحول للأحمر لحظة إصابة عدو ثم تعود
		var p := _aim_screen()
		var red := _hit_flash > 0.0
		_hud.draw_circle(p, (6.1 if red else 5.4) * s, Color(0, 0, 0, 0.35 * al))
		_hud.draw_circle(p, (4.4 if red else 3.4) * s, Color(1.0, 0.12, 0.08, 1.0) if red else Color(1, 1, 1, 0.95 * al))
		var sr := _spread_radius_px()
		if sr > 4.0 * s:   # the ring is where the bullets can land: it grows with continuous fire / movement
			_hud.draw_arc(p, sr, 0.0, TAU, 48, Color(0, 0, 0, 0.25 * al), 3.0 * s, true)
			_hud.draw_arc(p, sr, 0.0, TAU, 48, Color(1, 1, 1, 0.55 * al), 1.4 * s, true)
	if _skull_t > 0.0:
		# headshot marker: the broken skull pops in above the crosshair, holds, then fades out and drifts up a little
		var t := 1.0 - _skull_t / SKULL_TIME                       # 0 -> 1
		var pop := 1.0 + 0.55 * pow(maxf(0.0, 1.0 - t / 0.18), 2.0)   # quick scale-in punch
		var fade := clampf((1.0 - t) / 0.35, 0.0, 1.0)             # fades in the last 35 %
		var sp := _aim_screen() + Vector2(0.0, (-46.0 - 14.0 * t) * s)
		SkullIcon.draw(_hud, sp, 22.0 * s * pop, true, fade)


## Shotgun reticle: an empty circle (nothing in the middle) whose edge is EXACTLY where the outermost pellets go.
## The pellets leave inside a cone of half-angle SHOTGUN_SPREAD_DEG around the aim line, so the circle is that angle projected with the
## camera's real field of view: radius_px = tan(angle) / tan(fov / 2) * (half of the screen side the fov belongs to). It follows the zoom (fov) every frame.
func _shotgun_ring_radius() -> float:
	var cam := player.get("camera") as Camera3D
	if cam == null or _hud == null:
		return 24.0
	var half_side: float = _hud.size.y * 0.5 if cam.keep_aspect == Camera3D.KEEP_HEIGHT else _hud.size.x * 0.5
	return tan(deg_to_rad(SHOTGUN_SPREAD_DEG)) / tan(deg_to_rad(cam.fov) * 0.5) * half_side


func _spread_radius_px() -> float:
	var deg := _spread_deg()
	var cam := player.get("camera") as Camera3D
	if deg <= 0.0 or cam == null or _hud == null:
		return 0.0
	var half_side: float = _hud.size.y * 0.5 if cam.keep_aspect == Camera3D.KEEP_HEIGHT else _hud.size.x * 0.5
	return tan(deg_to_rad(deg)) / tan(deg_to_rad(cam.fov) * 0.5) * half_side


func _draw_shotgun_ring(p: Vector2, s: float, al: float) -> void:
	var r := maxf(_shotgun_ring_radius(), 6.0 * s)
	var red := _hit_flash > 0.0
	var col := Color(1.0, 0.12, 0.08, 1.0) if red else Color(1, 1, 1, 0.95 * al)
	_hud.draw_arc(p, r, 0.0, TAU, 72, Color(0, 0, 0, 0.40 * al), 4.6 * s, true)   # dark edge so it reads on any background
	_hud.draw_arc(p, r, 0.0, TAU, 72, col, 2.2 * s, true)


# ───────────────────────────── الضبط والحفظ ─────────────────────────────

## Zoom bar (left) + night-vision button, drawn only while the sniper scope is open.
func _draw_scope_controls(s: float, al: float) -> void:
	var x := ZOOM_BAR_X * s
	var y0 := ZOOM_BAR_Y0 * s
	var y1 := ZOOM_BAR_Y1 * s
	var f := log(_zoom / ZOOM_MIN) / log(ZOOM_MAX / ZOOM_MIN)
	var ky := lerpf(y1, y0, f)
	var white := Color(1, 1, 1, 0.9 * al)
	_hud.draw_line(Vector2(x, y0), Vector2(x, y1), Color(0, 0, 0, 0.6 * al), 10.0 * s, true)
	_hud.draw_line(Vector2(x, y0), Vector2(x, y1), Color(1, 1, 1, 0.28 * al), 4.0 * s, true)
	_hud.draw_line(Vector2(x, ky), Vector2(x, y1), Color(0.35, 1.0, 0.45, 0.9 * al), 4.0 * s, true)
	for i in 6:
		var ty := lerpf(y1, y0, float(i) / 5.0)
		_hud.draw_line(Vector2(x - 12.0 * s, ty), Vector2(x - 5.0 * s, ty), Color(1, 1, 1, 0.5 * al), 2.0 * s)
	_hud.draw_circle(Vector2(x, ky), 15.0 * s, Color(0, 0, 0, 0.55 * al))
	_hud.draw_circle(Vector2(x, ky), 11.0 * s, white)
	var font := ThemeDB.fallback_font
	_hud.draw_string(font, Vector2(x + 24.0 * s, ky + 7.0 * s), "%.1fx" % _zoom, HORIZONTAL_ALIGNMENT_LEFT, -1, int(22.0 * s), white)
	_hud.draw_string(font, Vector2(x - 8.0 * s, y0 - 12.0 * s), "+", HORIZONTAL_ALIGNMENT_LEFT, -1, int(24.0 * s), white)
	_hud.draw_string(font, Vector2(x - 6.0 * s, y1 + 30.0 * s), "-", HORIZONTAL_ALIGNMENT_LEFT, -1, int(26.0 * s), white)
	var c := Vector2(NV_BTN[0]) * s
	var r := float(NV_BTN[1]) * s
	_hud.draw_circle(c, r, Color(0.05, 0.35, 0.10, 0.85 * al) if _nv else Color(0.10, 0.09, 0.09, 0.62 * al))
	_hud.draw_arc(c, r - 1.0, 0.0, TAU, 48, Color(0.3, 1.0, 0.4, 0.9 * al) if _nv else Color(1, 1, 1, 0.2 * al), 2.5 * s, true)
	_hud.draw_string(font, c + Vector2(-r * 0.55, r * 0.22), "NV", HORIZONTAL_ALIGNMENT_LEFT, -1, int(r * 0.7), Color(0.4, 1.0, 0.5, al) if _nv else white)
