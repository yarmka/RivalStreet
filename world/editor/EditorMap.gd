extends Control
## Map of the whole world for the city editor: ground from the heights, roads from the project. A tap goes there.

var view := Rect2()   # world metres (x, z) shown
var here := Vector2.ZERO
var _host: Node
var _lines: Array = []
var _ground: ImageTexture
var _whole := Rect2()
var _city := Rect2()
var _ground_of := Rect2()


func setup(host: Node, lines: Array) -> void:
	_host = host
	_lines = lines
	var x0: float = host.get("_x0")
	var z0: float = host.get("_z0")
	_whole = Rect2(x0, z0, -2.0 * x0, -2.0 * z0)
	var first := true
	for l in lines:
		for p in (l["pts"] as PackedVector3Array):
			if first:
				_city = Rect2(p.x, p.z, 0, 0)
				first = false
			else:
				_city = _city.expand(Vector2(p.x, p.z))
	_city = _city.grow(600.0) if not first else _whole
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true


func show_whole(whole: bool) -> void:
	var r := _whole if whole else _city
	# same shape as the control, so nothing is stretched
	var aspect := maxf(size.x, 1.0) / maxf(size.y, 1.0)
	var w := maxf(r.size.x, r.size.y * aspect)
	var s := Vector2(w, w / aspect)
	view = Rect2(r.get_center() - s * 0.5, s)
	_bake()
	queue_redraw()


func _bake() -> void:
	if _ground != null and _ground_of == view:
		return
	_ground_of = view
	var w := 200
	var h := maxi(1, int(w * view.size.y / view.size.x))
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	for j in h:
		for i in w:
			var x := view.position.x + view.size.x * (i + 0.5) / w
			var z := view.position.y + view.size.y * (j + 0.5) / h
			var col := Color(0.08, 0.2, 0.36)
			if _whole.has_point(Vector2(x, z)):
				var y: float = _host.height_at(x, z)
				if y > 0.0:
					col = Color(0.26, 0.4, 0.22).lerp(Color(0.62, 0.55, 0.42), clampf(y / 250.0, 0.0, 1.0))
					col = col.lerp(Color(0.92, 0.92, 0.94), clampf((y - 350.0) / 500.0, 0.0, 1.0))
			img.set_pixel(i, j, col)
	_ground = ImageTexture.create_from_image(img)


func to_world(at: Vector2) -> Vector2:   # at = screen position
	var local := at - global_position
	return view.position + local / size * view.size


func _draw() -> void:
	if _ground == null:
		return
	draw_texture_rect(_ground, Rect2(Vector2.ZERO, size), false)
	var k := size / view.size
	for l in _lines:
		var pts := PackedVector2Array()
		for p in (l["pts"] as PackedVector3Array):
			pts.append((Vector2(p.x, p.z) - view.position) * k)
		draw_polyline(pts, Color(0.95, 0.93, 0.85, 0.85), maxf(1.0, float(l["width"]) * k.x))
	var me := (here - view.position) * k
	draw_circle(me, 6.0, Color(1.0, 0.25, 0.2))
	draw_arc(me, 10.0, 0.0, TAU, 20, Color.WHITE, 2.0)
