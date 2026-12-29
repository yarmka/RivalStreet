extends "res://ui/touch/TouchActions.gd"



# ---------------------------------------------------------------- baked atlas (one texture = one batch)
# Discs/rings were drawn as antialiased circles + 64-segment arcs (lots of geometry, and every icon texture broke the batch).
# Now: one white disc + one white ring baked once, packed with every button icon into ONE texture, drawn with draw_texture_rect_region.
var _atlas_tex: ImageTexture = null
var _atlas_failed: bool = false
var _atlas_rects: Dictionary = {}      # key -> Rect2 (region in the atlas)
var _a_disc_r: Rect2 = Rect2()
var _a_ring_r: Rect2 = Rect2()
const ATLAS_W: int = 1024
const DISC_PX: int = 128


func _bake_disc(ring: bool) -> Image:
	var img := Image.create(DISC_PX, DISC_PX, false, Image.FORMAT_RGBA8)
	var c := (DISC_PX - 1) * 0.5
	var R := DISC_PX * 0.5 - 0.5
	var th := DISC_PX * 0.035   # ring thickness (~2 px on a 60 px radius)
	for y in DISC_PX:
		for x in DISC_PX:
			var d := Vector2(x - c, y - c).length()
			var a := clampf(R + 0.5 - d, 0.0, 1.0)
			if ring:
				a = minf(a, clampf(d - (R - th) + 0.5, 0.0, 1.0))
			img.set_pixel(x, y, Color(1, 1, 1, a))
	return img


func _build_atlas() -> void:
	_atlas_failed = true   # stays true unless everything packs fine: the old direct drawing is the fallback
	var atlas := Image.create(ATLAS_W, ATLAS_W, false, Image.FORMAT_RGBA8)
	var x := 2
	var y := 2
	var row_h := 0
	var items: Array = [["disc", _bake_disc(false)], ["ring", _bake_disc(true)]]
	for id in _icons:
		var t: Texture2D = _icons[id]
		var im: Image = t.get_image() if t != null else null
		if im != null:
			items.append(["i_" + String(id), im])
	for id in _car_icons:
		var t2: Texture2D = _car_icons[id]
		var im2: Image = t2.get_image() if t2 != null else null
		if im2 != null:
			items.append(["c_" + String(id), im2])
	for it in items:
		var im3: Image = it[1]
		if im3.is_compressed():
			if im3.decompress() != OK:
				continue
		if im3.get_format() != Image.FORMAT_RGBA8:
			im3.convert(Image.FORMAT_RGBA8)
		var w := im3.get_width()
		var h := im3.get_height()
		if w > ATLAS_W - 4:
			continue
		if x + w + 2 > ATLAS_W:
			x = 2
			y += row_h + 2
			row_h = 0
		if y + h + 2 > ATLAS_W:
			return   # does not fit: keep the fallback
		atlas.blit_rect(im3, Rect2i(0, 0, w, h), Vector2i(x, y))
		_atlas_rects[it[0]] = Rect2(x, y, w, h)
		x += w + 2
		row_h = maxi(row_h, h)
	if not _atlas_rects.has("disc") or not _atlas_rects.has("ring"):
		return
	_a_disc_r = _atlas_rects["disc"]
	_a_ring_r = _atlas_rects["ring"]
	_atlas_tex = SafeTex.from_image(atlas)
	_atlas_failed = false


func _atlas_ready() -> bool:
	if _atlas_tex == null and not _atlas_failed:
		_build_atlas()
	return _atlas_tex != null


func _disc(p: Vector2, r: float, col: Color) -> void:
	if _atlas_ready():
		_canvas.draw_texture_rect_region(_atlas_tex, Rect2(p - Vector2(r, r), Vector2(r, r) * 2.0), _a_disc_r, col)
	else:
		_canvas.draw_circle(p, r, col, true, -1.0, true)


func _ring(p: Vector2, r: float, col: Color, width: float) -> void:
	if _atlas_ready():
		_canvas.draw_texture_rect_region(_atlas_tex, Rect2(p - Vector2(r, r), Vector2(r, r) * 2.0), _a_ring_r, col)
	else:
		_canvas.draw_arc(p, r, 0.0, TAU, 48, col, width, true)


## Draws an icon texture from the atlas when it was packed, otherwise the texture itself.
func _tex(tex: Texture2D, key: String, rect: Rect2, col: Color) -> void:
	if _atlas_ready() and _atlas_rects.has(key):
		_canvas.draw_texture_rect_region(_atlas_tex, rect, _atlas_rects[key], col)
	else:
		_canvas.draw_texture_rect(tex, rect, false, col)


## Soft shadow instead of draw_string_outline (outline = extra glyph geometry every redraw).
func _shadow_text(font: Font, pos: Vector2, txt: String, fs: int, col: Color, shadow: Color = Color(0, 0, 0, 0.6)) -> void:
	var o := maxf(1.5, float(fs) * 0.07)
	for d in [Vector2(-o, 0), Vector2(o, 0), Vector2(0, o)]:
		_canvas.draw_string(font, pos + d, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, shadow)
	_canvas.draw_string(font, pos, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


# ---------------------------------------------------------------- drawing
func _draw_ui() -> void:
	if not visible:
		return
	var c := _canvas
	# (the red damage vignette is drawn by DeathScreen.gd as a smooth gradient)
	if drone_mode:
		_draw_joystick()
		for id in _active_ids():
			_draw_button(id)
		return
	if car_mode and heli_getout:
		_draw_joystick()
		for id in HELI_IDS:
			_draw_button(id)
		if _cs_t > 0.01:
			_draw_car_settings()
		var hfont := ThemeDB.fallback_font
		var hfs := int(26.0 * _s)
		for e in [[_heli_kmh, " KMH", 1577.0], [_heli_alt, " ALT", 1401.0]]:
			var htxt := "%d%s" % [e[0], e[1]]
			var htw := hfont.get_string_size(htxt, HORIZONTAL_ALIGNMENT_LEFT, -1, hfs).x
			var htp := _ref_to_screen(Vector2(float(e[2]), 133), "r") + Vector2(-htw, 0)
			_shadow_text(hfont, htp, htxt, hfs, Color(1, 1, 1, 0.97))
		return
	if car_mode:
		var draw_ids: Array = _active_ids()
		if _menu_t > 0.01 and _menu_t <= 0.6 and not car_passenger:
			draw_ids.append_array(CAR_FOLD_IDS)   # the top row is still unfolding / folding
		for id in draw_ids:
			_draw_button(id)
		if _cs_t > 0.01:
			_draw_car_settings()
		if car_drive_ui:
			var font := ThemeDB.fallback_font
			var fs := int(26.0 * _s)
			var txt := "%d KMH" % _car_kmh
			if bike_mode:
				txt = "%s   %s" % ["N" if _bike_gear == 0 else str(_bike_gear), txt]
			var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			var tp := _ref_to_screen(Vector2(1577, 133), "r") + Vector2(-tw, 0)
			_shadow_text(font, tp, txt, fs, Color(1, 1, 1, 0.97))
		return
	_draw_joystick()
	for id in _foot_ids() + (["c_enter"] if car_prompt else []) + (["d_eye"] if drone_ready else []) + (_fold_ids() if _menu_t > 0.01 else []) + (["jump"] if (show_jump_button and not false) else []):
		_draw_button(id)


func _draw_joystick() -> void:
	_draw_stick(_joy_center, move_vector)


func _draw_stick(center: Vector2, vec: Vector2) -> void:
	var c := _canvas
	_disc(center, _joy_radius, Color(0.20, 0.19, 0.19, 0.45))
	_ring(center, _joy_radius, JOY_RING, 2.0 * _s)
	var thumb := center + vec * (_joy_radius - _thumb_radius * 0.6)
	_disc(thumb, _thumb_radius, Color(0.10, 0.09, 0.09, 0.72))
	_ring(thumb, _thumb_radius, Color(0.5, 0.48, 0.48, 0.45), 2.0 * _s)


func _round_rect(rect: Rect2, color: Color, radius: float = -1.0, border: float = 0.0) -> void:
	if rect.size.x <= 0.5 or rect.size.y <= 0.5:
		return
	var sb := StyleBoxFlat.new()
	if border > 0.0:
		sb.bg_color = Color(0, 0, 0, 0)
		sb.border_color = color
		sb.set_border_width_all(int(maxf(1.0, border)))
		sb.draw_center = false
	else:
		sb.bg_color = color
	var r := int(rect.size.y * 0.5) if radius < 0.0 else int(radius)
	sb.set_corner_radius_all(r)
	sb.anti_aliasing = true
	_canvas.draw_style_box(sb, rect)


func _draw_button(id: String) -> void:
	var c := _canvas
	var st := _button_state(id)
	var pos: Vector2 = st["pos"]
	var alpha: float = st["alpha"]
	var rad: float = float(st["rad"]) * float(_press_scale[id])
	if alpha <= 0.01:
		return
	var pressed := _btn_touch.has(id)
	if id == "d_strike" or id == "d_vision" or id == "d_flip":
		_draw_drone_action(id, pos, rad, alpha, pressed)
		return
	var heli_enter := id == "c_enter" and _prompt_heli
	if _car_icons.has(id) and (car_mode or id == "c_enter") and not heli_enter:
		# exact look of the reference: plain black 48 % circle + the icon cut from the screenshot (no ring, no tint)
		var f := FILL_CAR_PRESSED if pressed else FILL_CAR
		f.a *= alpha
		_disc(pos, rad, f)
		var ctex: Texture2D = _car_icons[id]
		var half := rad * 0.95
		_tex(ctex, "c_" + id, Rect2(pos - Vector2(half, half), Vector2(half, half) * 2.0), Color(1, 1, 1, alpha))
		return
	var fill := FILL_CAR if (car_mode and id == "phone") else (FILL_LIGHT if (id == "phone" or CAR_LIGHT_IDS.has(id)) else (FILL_CAR if (car_mode or heli_enter) else FILL))
	if pressed:
		fill = FILL_PRESSED
	fill.a *= alpha
	_disc(pos, rad, fill)
	_ring(pos, rad - 1.0, Color(1, 1, 1, 0.10 * alpha), 2.0 * _s)
	var ip := pos
	if id == "phone":
		ip = _ref_to_screen(Vector2(1558, 680), "r")
	if _icons.has(id):
		var tex: Texture2D = _icons[id]
		# run/crouch PNGs are the whole circle (icon already placed inside it, copied from the reference): draw them at 2x radius.
		var sz := Vector2.ONE * rad * (2.0 if (id == "run" or id == "crouch") else 1.1)
		_tex(tex, "i_" + id, Rect2(ip - sz * 0.5, sz), Color(1, 1, 1, alpha))
		return
	var k := minf(rad, 80.0 * _s) / 50.0 * 0.62  # px per icon unit; icons are drawn in a 100x100 box
	var col := Color(ICON.r, ICON.g, ICON.b, ICON.a * alpha)
	if id == "run" or id == "crouch":
		k *= 1.35
	if id == "c_sig_l" or id == "c_sig_r":
		var d := -1.0 if id == "c_sig_l" else 1.0
		var amber := Color(1.0, 0.62, 0.05, col.a)
		_poly(ip, k, [Vector2(42 * d, 0), Vector2(4 * d, -34), Vector2(4 * d, 34)], amber)
		_poly(ip, k, [Vector2(6 * d, -14), Vector2(-40 * d, -14), Vector2(-40 * d, 14), Vector2(6 * d, 14)], amber)
		return
	if BIKE_IDS.has(id):
		var font := ThemeDB.fallback_font
		var label := "+" if id == "c_gup" else ("-" if id == "c_gdown" else ("A" if bike_auto else "M"))
		var fs := int(rad * 1.0)
		var tw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		c.draw_string(font, pos + Vector2(-tw * 0.5, fs * 0.35), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
		return
	_draw_icon("h_exit" if heli_enter else id, ip, k, col)


## Thick limb with round joints (used by the little pictogram people).
func _limb(pts: Array, p: Vector2, k: float, width: float, col: Color) -> void:
	var line := PackedVector2Array()
	for q in pts:
		line.append(p + (q as Vector2) * k)
	_canvas.draw_polyline(line, col, width * k, true)
	for q in pts:
		_canvas.draw_circle(p + (q as Vector2) * k, width * k * 0.5, col, true, -1.0, true)


func _dot(p: Vector2, k: float, at: Vector2, r: float, col: Color) -> void:
	_canvas.draw_circle(p + at * k, r * k, col, true, -1.0, true)


func _poly(p: Vector2, k: float, pts: Array, col: Color) -> void:
	var v := PackedVector2Array()
	for q in pts:
		v.append(p + (q as Vector2) * k)
	_canvas.draw_colored_polygon(v, col)


## The two big action buttons of the drone view: STRIKE (red, pulses when a target is under the crosshair, solid while the attack run is on)
## and VISION (ring colour + label show the mode: day / night vision / thermal).
func _draw_drone_action(id: String, pos: Vector2, rad: float, alpha: float, pressed: bool) -> void:
	var c := _canvas
	var t := Time.get_ticks_msec() / 1000.0
	var font := ThemeDB.fallback_font
	var fs := int(21.0 * _s)
	var label := ""
	var ring := Color(1, 1, 1, 0.9)
	var fill := Color(0.06, 0.06, 0.07, 0.62)
	var icon_col := Color(1, 1, 1, 0.95)
	var k := minf(rad, 90.0 * _s) / 50.0 * 0.62
	if id == "d_strike":
		ring = Color(1.0, 0.22, 0.16, 0.95)
		fill = Color(0.28, 0.03, 0.03, 0.70)
		label = "STRIKE"
		if drone_strike_active:
			label = "LOCKED"
			fill = Color(0.80, 0.06, 0.05, 0.88)
			icon_col = Color(1, 1, 1, 0.55 + 0.45 * (0.5 + 0.5 * sin(t * 14.0)))
		elif drone_track:
			# a tracked heat source: the whole button blinks (bright red <-> dark) with a double ring, "press me"
			var blink := 0.5 + 0.5 * sin(t * 12.0)
			c.draw_arc(pos, rad + 8.0 * _s + blink * 7.0 * _s, 0.0, TAU, 64, Color(1.0, 0.25, 0.18, (0.85 - 0.55 * blink) * alpha), 4.0 * _s, true)
			fill = Color(0.30, 0.03, 0.03, 0.78).lerp(Color(0.95, 0.10, 0.07, 0.92), blink)
			icon_col = Color(1, 1, 1, 0.65 + 0.35 * blink)
			label = "STRIKE"
		elif drone_aim_hit:
			var pulse := 0.5 + 0.5 * sin(t * 6.0)
			c.draw_arc(pos, rad + 7.0 * _s + pulse * 6.0 * _s, 0.0, TAU, 64, Color(1.0, 0.22, 0.16, (0.55 - 0.35 * pulse) * alpha), 3.0 * _s, true)
			fill = Color(0.42, 0.04, 0.04, 0.78)
		else:
			icon_col = Color(1, 0.7, 0.68, 0.7)
			ring.a = 0.55
		if pressed:
			fill = fill.lightened(0.25)
	elif id == "d_flip":
		ring = Color(0.30, 0.85, 1.0, 0.95)
		fill = Color(0.02, 0.14, 0.20, 0.70)
		icon_col = Color(0.65, 0.92, 1.0, 1.0)
		label = "FLIP"
		if pressed:
			fill = fill.lightened(0.25)
	else:
		match drone_vision_mode:
			1:
				ring = Color(0.25, 1.0, 0.40, 0.95)
				fill = Color(0.02, 0.20, 0.05, 0.70)
				icon_col = Color(0.55, 1.0, 0.6, 1.0)
				label = "NIGHT"
			2:
				ring = Color(1.0, 0.45, 0.12, 0.95)
				fill = Color(0.22, 0.07, 0.02, 0.70)
				icon_col = Color(1.0, 0.62, 0.35, 1.0)
				label = "THERMAL"
			_:
				label = "DAY"
		if pressed:
			fill = fill.lightened(0.25)
	fill.a *= alpha
	ring.a *= alpha
	icon_col.a *= alpha
	c.draw_circle(pos, rad, fill, true, -1.0, true)
	c.draw_arc(pos, rad - 1.5 * _s, 0.0, TAU, 64, ring, (4.0 if drone_strike_active and id == "d_strike" else 3.0) * _s, true)
	c.draw_arc(pos, rad - 9.0 * _s, 0.0, TAU, 64, Color(ring.r, ring.g, ring.b, ring.a * 0.25), 1.5 * _s, true)
	if id == "d_strike":
		# target reticle: ring, four gaps with ticks, centre dot
		c.draw_arc(pos, 21.0 * k * 1.7, 0.0, TAU, 40, icon_col, 4.5 * k, true)
		for a in [0.0, PI * 0.5, PI, PI * 1.5]:
			var d := Vector2(cos(a), sin(a))
			_limb([d * 27.0, d * 40.0], pos, k * 1.15, 5.0, icon_col)
		_dot(pos, k, Vector2.ZERO, 6.5, icon_col)
	elif id == "d_flip":
		# circular arrow: a looping flip
		var ar := 21.0 * k * 1.5
		c.draw_arc(pos, ar, -0.3, 4.6, 32, icon_col, 5.0 * k, true)
		var tip := pos + Vector2(cos(-0.3), sin(-0.3)) * ar
		c.draw_colored_polygon(PackedVector2Array([tip + Vector2(-9, -4) * k * 1.2, tip + Vector2(9, -4) * k * 1.2, tip + Vector2(2, 13) * k * 1.2]), icon_col)
	else:
		_draw_icon("d_eye", pos, k * 0.95, icon_col)
	var tw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var tp := pos + Vector2(-tw * 0.5, rad + 22.0 * _s)
	_shadow_text(font, tp, label, fs, Color(ring.r, ring.g, ring.b, minf(1.0, ring.a + 0.1)), Color(0, 0, 0, 0.7 * alpha))


func _heli_icon_tex() -> Texture2D:
	if not _heli_tex_checked:
		_heli_tex_checked = true
		if ResourceLoader.exists("res://ui/icons/heli_icon.png"):
			_heli_tex = ResourceTrace.load_res("res://ui/icons/heli_icon.png") as Texture2D
	return _heli_tex


func _draw_icon(id: String, p: Vector2, k: float, col: Color) -> void:
	var c := _canvas
	match id:
		"run":
			# sprinter: leaning torso, pumping arms, long stride
			_dot(p, k, Vector2(16, -38), 8.5, col)
			_limb([Vector2(10, -25), Vector2(-2, 0)], p, k, 13.0, col)
			_limb([Vector2(9, -22), Vector2(25, -14), Vector2(36, -26)], p, k, 7.5, col)
			_limb([Vector2(7, -22), Vector2(-9, -12), Vector2(-24, -20)], p, k, 7.5, col)
			_limb([Vector2(-2, 0), Vector2(18, 10), Vector2(12, 32), Vector2(24, 36)], p, k, 9.0, col)
			_limb([Vector2(-2, 0), Vector2(-16, 16), Vector2(-36, 12)], p, k, 9.0, col)
		"crouch":
			# kneeling person: one knee up, one knee down
			_dot(p, k, Vector2(-8, -36), 8.5, col)
			_limb([Vector2(-6, -24), Vector2(2, 2)], p, k, 13.0, col)
			_limb([Vector2(-4, -22), Vector2(14, -12), Vector2(22, -22)], p, k, 7.5, col)
			_limb([Vector2(2, 2), Vector2(24, 6), Vector2(22, 30)], p, k, 9.0, col)
			_limb([Vector2(2, 2), Vector2(-6, 30), Vector2(-28, 32)], p, k, 9.0, col)
		"more":
			var up := _menu_t > 0.5
			if up:
				_limb([Vector2(-8, -22), Vector2(10, 0), Vector2(-8, 22)], p, k, 8.0, col)
			else:
				for dx in [-26.0, 0.0, 26.0]:
					_dot(p, k, Vector2(dx, 0), 8.0, col)
		"build":
			BuildMenu.draw_hammer(c, p, k, col)
		"d_calib":
			# re-centre: ring + cross
			c.draw_arc(p, 24.0 * k, 0.0, TAU, 40, col, 5.0 * k, true)
			_limb([Vector2(-38, 0), Vector2(-30, 0)], p, k, 5.0, col)
			_limb([Vector2(30, 0), Vector2(38, 0)], p, k, 5.0, col)
			_limb([Vector2(0, -38), Vector2(0, -30)], p, k, 5.0, col)
			_limb([Vector2(0, 30), Vector2(0, 38)], p, k, 5.0, col)
			_dot(p, k, Vector2.ZERO, 6.0, col)
		"d_back":
			# back to the player: arrow turning back + a small bar
			_limb([Vector2(26, 0), Vector2(-26, 0)], p, k, 8.0, col)
			_limb([Vector2(-4, -22), Vector2(-26, 0), Vector2(-4, 22)], p, k, 8.0, col)
		"d_eye":
			# eye: lens-shaped lids + pupil (drone camera)
			var up_lid: Array = []
			var dn_lid: Array = []
			for i in range(-4, 5):
				var tt := float(i) / 4.0
				up_lid.append(Vector2(38.0 * tt, -22.0 * (1.0 - tt * tt)))
				dn_lid.append(Vector2(38.0 * tt, 22.0 * (1.0 - tt * tt)))
			_limb(up_lid, p, k, 7.0, col)
			_limb(dn_lid, p, k, 7.0, col)
			_dot(p, k, Vector2.ZERO, 11.0, col)
		"exit":
			# pause icon: two rounded bars (this button opens the pause menu)
			var kk := k * 1.45
			_round_rect(Rect2(p + Vector2(-19, -25) * kk, Vector2(13, 50) * kk), col, 4.5 * kk)
			_round_rect(Rect2(p + Vector2(6, -25) * kk, Vector2(13, 50) * kk), col, 4.5 * kk)
		"chat":
			var font := ThemeDB.fallback_font
			var fs := int(54.0 * k * 0.62)
			var tw := font.get_string_size("CHAT", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			c.draw_string(font, p + Vector2(-tw * 0.5, fs * 0.35), "CHAT", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
		"mic":
			_round_rect(Rect2(p + Vector2(-13, -42) * k, Vector2(26, 50) * k), col, 13.0 * k)
			c.draw_arc(p + Vector2(0, -4) * k, 24.0 * k, 0.15, PI - 0.15, 32, col, 6.0 * k, true)
			_limb([Vector2(0, 20), Vector2(0, 38)], p, k, 6.0, col)
			_limb([Vector2(-14, 40), Vector2(14, 40)], p, k, 6.0, col)
		"like":
			if car_mode:   # radio
				_round_rect(Rect2(p + Vector2(-44, -16) * k, Vector2(88, 56) * k), col, 9.0 * k)
				_limb([Vector2(20, -16), Vector2(34, -42)], p, k, 5.0, col)
				_dot(p, k, Vector2(-18, 12), 15.0, FILL_CAR)
				_dot(p, k, Vector2(-18, 12), 6.0, col)
				_dot(p, k, Vector2(24, 4), 5.0, FILL_CAR)
				_dot(p, k, Vector2(24, 24), 5.0, FILL_CAR)
				return
			# thumbs up: cuff + hand
			_round_rect(Rect2(p + Vector2(-40, -6) * k, Vector2(20, 46) * k), col, 4.0 * k)
			_poly(p, k, [Vector2(-14, -4), Vector2(2, -40), Vector2(14, -38), Vector2(18, -26), Vector2(10, -8), Vector2(38, -8), Vector2(42, 0), Vector2(36, 38), Vector2(30, 42), Vector2(-14, 42)], col)
		"video":
			_round_rect(Rect2(p + Vector2(-42, -24) * k, Vector2(54, 48) * k), col, 10.0 * k)
			_poly(p, k, [Vector2(18, -6), Vector2(44, -22), Vector2(44, 22), Vector2(18, 6)], col)
		"phone":
			_round_rect(Rect2(p + Vector2(-20, -38) * k, Vector2(40, 76) * k), col, 9.0 * k, 5.0 * k)
			_limb([Vector2(-7, 28), Vector2(7, 28)], p, k, 5.0, col)
		"h_up":
			_poly(p, k, [Vector2(0, -34), Vector2(-46, 26), Vector2(46, 26)], col)
			_limb([Vector2(0, -34), Vector2(-46, 26), Vector2(46, 26), Vector2(0, -34)], p, k, 10.0, col)
		"h_down":
			_poly(p, k, [Vector2(0, 34), Vector2(-46, -26), Vector2(46, -26)], col)
			_limb([Vector2(0, 34), Vector2(-46, -26), Vector2(46, -26), Vector2(0, 34)], p, k, 10.0, col)
		"h_fire":
			# fire: three bullets flying to the right, with their speed lines
			var fc := Color(1.0, 0.42, 0.12, col.a)
			for by in [-26.0, 0.0, 26.0]:
				_limb([Vector2(-6, by), Vector2(34, by)], p, k, 9.0, fc)
				_poly(p, k, [Vector2(34, by - 8), Vector2(50, by), Vector2(34, by + 8)], fc)
			_limb([Vector2(-40, -26), Vector2(-14, -26)], p, k, 4.0, fc)
			_limb([Vector2(-40, 0), Vector2(-14, 0)], p, k, 4.0, fc)
			_limb([Vector2(-40, 26), Vector2(-14, 26)], p, k, 4.0, fc)
		"h_exit":
			# helicopter get-in / get-out icon: the picture ui/icons/heli_icon.png (white silhouette, tinted like the other icons)
			var ht := _heli_icon_tex()
			if ht != null:
				var hw := 132.0 * k
				var hh := hw * ht.get_size().y / ht.get_size().x
				c.draw_texture_rect(ht, Rect2(p - Vector2(hw, hh) * 0.5, Vector2(hw, hh)), false, col)
				return
			# fallback (no picture in the project): cabin, tail boom + fin, main rotor, skids
			_poly(p, k, [Vector2(-34, 2), Vector2(-26, -16), Vector2(-4, -22), Vector2(22, -14), Vector2(28, 0), Vector2(22, 14), Vector2(-26, 14)], col)
			_limb([Vector2(20, -6), Vector2(58, -10)], p, k, 8.0, col)
			_poly(p, k, [Vector2(50, -8), Vector2(58, -28), Vector2(64, -26), Vector2(62, -6)], col)
			_limb([Vector2(-52, -34), Vector2(46, -34)], p, k, 5.0, col)
			_limb([Vector2(-4, -22), Vector2(-4, -34)], p, k, 5.0, col)
			_limb([Vector2(-34, 30), Vector2(24, 30)], p, k, 5.0, col)
			_limb([Vector2(-18, 14), Vector2(-18, 30)], p, k, 4.0, col)
			_limb([Vector2(8, 14), Vector2(8, 30)], p, k, 4.0, col)
			_poly(p, k, [Vector2(-28, -4), Vector2(-20, -14), Vector2(-6, -16), Vector2(-6, 2), Vector2(-28, 2)], FILL_CAR)
		"c_left":
			_poly(p, k, [Vector2(-34, 0), Vector2(30, -50), Vector2(30, 50)], col)
			_limb([Vector2(-34, 0), Vector2(30, -50), Vector2(30, 50), Vector2(-34, 0)], p, k, 10.0, col)
		"c_right":
			_poly(p, k, [Vector2(34, 0), Vector2(-30, -50), Vector2(-30, 50)], col)
			_limb([Vector2(34, 0), Vector2(-30, -50), Vector2(-30, 50), Vector2(34, 0)], p, k, 10.0, col)
		"c_gas":
			_round_rect(Rect2(p + Vector2(-24, -56) * k, Vector2(48, 112) * k), col, 9.0 * k)
			for i in 4:
				var yy := -40.0 + i * 24.0
				_limb([Vector2(-14, yy + 12), Vector2(14, yy - 8)], p, k, 4.0, FILL_CAR)
		"c_brake":
			_poly(p, k, [Vector2(-50, -34), Vector2(50, -34), Vector2(50, 6), Vector2(36, 32), Vector2(-36, 32), Vector2(-50, 6)], col)
			for i in 5:
				var xx := -32.0 + i * 16.0
				_limb([Vector2(xx - 6, 22), Vector2(xx + 6, -16)], p, k, 4.0, FILL_CAR)
		"c_horn":
			_round_rect(Rect2(p + Vector2(-46, -14) * k, Vector2(30, 28) * k), col, 9.0 * k)
			_poly(p, k, [Vector2(-18, -12), Vector2(38, -40), Vector2(38, 40), Vector2(-18, 12)], col)
			_dot(p, k, Vector2(-30, 0), 6.0, FILL_CAR)
			_limb([Vector2(-34, 12), Vector2(-26, 34), Vector2(-8, 34)], p, k, 6.0, col)
		"c_getout":
			_poly(p, k, [Vector2(-48, 8), Vector2(-42, -4), Vector2(-20, -22), Vector2(16, -22), Vector2(36, -6), Vector2(50, 0), Vector2(50, 16), Vector2(-48, 16)], col)
			_dot(p, k, Vector2(-26, 18), 11.0, col)
			_dot(p, k, Vector2(28, 18), 11.0, col)
			_dot(p, k, Vector2(-26, 18), 5.0, FILL_CAR)
			_dot(p, k, Vector2(28, 18), 5.0, FILL_CAR)
		"c_lights":
			_poly(p, k, [Vector2(-44, 0), Vector2(-38, -18), Vector2(-22, -30), Vector2(2, -32), Vector2(12, -26), Vector2(12, 26), Vector2(2, 32), Vector2(-22, 30), Vector2(-38, 18)], col)
			for i in 4:
				_limb([Vector2(24, -24 + i * 16), Vector2(50, -24 + i * 16)], p, k, 5.0, col)
		"c_back":   # a U-turn arrow = look behind
			_limb([Vector2(30, 36), Vector2(30, -8), Vector2(10, -30), Vector2(-14, -30)], p, k, 8.0, col)
			_poly(p, k, [Vector2(-40, -30), Vector2(-14, -50), Vector2(-14, -10)], col)
		"c_aim":
			var ac := col if car_aim_state == 0 else (Color(1.0, 0.62, 0.12, col.a) if car_aim_state == 1 else Color(1.0, 0.3, 0.08, col.a))
			c.draw_arc(p, 30.0 * k, 0.0, TAU, 40, ac, 6.0 * k, true)
			_dot(p, k, Vector2.ZERO, 6.0, ac)
			for d in [Vector2(0, -1), Vector2(0, 1), Vector2(-1, 0), Vector2(1, 0)]:
				_limb([d * 22.0, d * 46.0], p, k, 6.0, ac)
		"c_hand":
			_dot(p, k, Vector2.ZERO, 42.0, col)
			_dot(p, k, Vector2.ZERO, 11.0, FILL_CAR)
			for i in 5:
				var a := TAU * float(i) / 5.0 - PI * 0.5
				_dot(p, k, Vector2(cos(a), sin(a)) * 25.0, 6.5, FILL_CAR)
		"jump":
			_limb([Vector2(-26, 6), Vector2(0, -20), Vector2(26, 6)], p, k, 9.0, col)
			_limb([Vector2(-26, 32), Vector2(0, 6), Vector2(26, 32)], p, k, 9.0, col)
