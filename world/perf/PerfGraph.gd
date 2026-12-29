extends Control
## رسم خفيف لآخر 120 إطار، يتحدّث كل 0.25 ثانية فقط.

var frames: PackedFloat32Array = PackedFloat32Array()
var _t: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	position = Vector2(10, 70)
	size = Vector2(240, 60)


func push(ms: float) -> void:
	frames.append(ms)
	if frames.size() > 120:
		frames.remove_at(0)
	_t += ms / 1000.0
	if _t >= 0.25:
		_t = 0.0
		queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.4))
	for i in frames.size():
		var ms: float = frames[i]
		var col: Color = Color.GREEN if ms <= 17.5 else (Color.YELLOW if ms <= 34.0 else Color.RED)
		draw_rect(Rect2(float(i) * 2.0, size.y - minf(ms, 60.0), 2.0, minf(ms, 60.0)), col)
