extends Control
## رسم شاشة الطبلون (كل القراءات).

const SIZE := Vector2(640, 384)
const WHITE := Color(0.93, 0.97, 1.0)
const DIM := Color(0.42, 0.50, 0.58)
const RED := Color(1.0, 0.13, 0.08)
const AMBER := Color(1.0, 0.62, 0.05)

var dash: Node  # DucatiDashboard


func _draw() -> void:
	if dash == null:
		return
	draw_rect(Rect2(Vector2.ZERO, SIZE), Color(0.008, 0.012, 0.018))
	if dash.boot < 0.35:
		var a: float = clampf(dash.boot / 0.12, 0.0, 1.0)
		_text("DUCATI", Vector2(320, 200), 92, Color(1.0, 0.1, 0.08, a))
		_text("XDIAVEL S", Vector2(320, 262), 34, Color(WHITE, a))
		return
	_draw_tach()
	_text(str(int(round(dash.shown_speed))), Vector2(290, 265), 150, WHITE)
	_text("km/h", Vector2(290, 300), 26, DIM)

	draw_rect(Rect2(482, 138, 130, 150), Color(0.07, 0.10, 0.14))
	_text("GEAR", Vector2(547, 164), 22, DIM)
	var g: String = "N" if dash.gear == 0 else str(dash.gear)
	_text(g, Vector2(547, 262), 100, Color(0.2, 1.0, 0.4) if dash.gear == 0 else WHITE)

	_bar(Vector2(28, 150), "FUEL", dash.fuel, AMBER if dash.fuel < 0.18 else WHITE)
	var hot: float = clampf((dash.engine_temp - 40.0) / 80.0, 0.0, 1.0)
	_bar(Vector2(92, 150), "TEMP", hot, RED if dash.engine_temp > 108.0 else WHITE)

	draw_line(Vector2(20, 320), Vector2(620, 320), Color(0.2, 0.3, 0.4), 2.0)
	_text("ODO %06d" % int(dash.odometer), Vector2(115, 358), 27, WHITE)
	_text(dash.ride_mode, Vector2(320, 358), 30, RED)
	var t := Time.get_time_dict_from_system()
	_text("%02d:%02d" % [t.hour, t.minute], Vector2(530, 358), 30, WHITE)


func _draw_tach() -> void:
	const N := 44
	var lit: int = int(round(dash.shown_rpm / dash.MAX_RPM * N))
	for i in N:
		var f := float(i) / (N - 1)
		var x := 24.0 + i * 13.5
		var h := 22.0 + 46.0 * pow(f, 1.6)
		var red: bool = f * dash.MAX_RPM >= dash.REDLINE
		var col := RED if red else WHITE.lerp(Color(0.25, 0.75, 1.0), 1.0 - f)
		if i >= lit:
			col = Color(col, 0.13)
		draw_rect(Rect2(x, 90.0 - h, 10.0, h), col)
	for k in 12:
		_text(str(k), Vector2(29.0 + k * (43.0 * 13.5 / 11.0), 114), 19, RED if k * 1000 >= dash.REDLINE else DIM)
	_text("x1000 rpm", Vector2(84, 42), 18, DIM)


func _bar(at: Vector2, label: String, value: float, col: Color) -> void:
	for i in 8:
		var on := i < int(ceil(value * 8.0))
		draw_rect(Rect2(at.x, at.y + (7 - i) * 16.0, 36, 12), col if on else Color(col, 0.12))
	_text(label, at + Vector2(18, 154), 18, DIM)


func _text(s: String, center_baseline: Vector2, size_px: int, col: Color) -> void:
	var font := ThemeDB.fallback_font
	var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
	draw_string(font, center_baseline - Vector2(w * 0.5, 0), s, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, col)
