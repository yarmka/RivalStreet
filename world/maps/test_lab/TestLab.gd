extends Node3D
## Admin-only test map (hidden from everybody else in the main menu): open flat area, stairs, ramps, ledges, walls, pillars and
## boxes. Built from code, no assets. The ragdoll test buttons are in TestPanel.gd.

const PP = preload("res://ui/PlayerProfile.gd")
const WaterQuery = preload("res://world/WaterQuery.gd")
const MovingCube = preload("res://world/maps/test_lab/MovingCube.gd")
const TestPanel = preload("res://world/maps/test_lab/TestPanel.gd")

## where the test buttons put the player: feet position, and the direction he faces
const SPOTS: Dictionary = {
	"start": [Vector3(0, 0.1, 12), Vector3(0, 0, -1)],
	"wall": [Vector3(-14, 0.1, -6.4), Vector3(0, 0, -1)],
	"stairs": [Vector3(12, 3.05, -13.5), Vector3(0, 0, 1)],
	"ramp": [Vector3(24, 4.1, -14.2), Vector3(0, 0, 1)],
	# slide tests (_slide_area)
	"slide10": [Vector3(-30, 2.95, 68), Vector3(0, 0, -1)],
	"slide20": [Vector3(-24, 5.95, 68), Vector3(0, 0, -1)],
	"slide35": [Vector3(-18, 11.35, 68), Vector3(0, 0, -1)],
	"slidewall": [Vector3(-11, 5.95, 68), Vector3(0, 0, -1)],
	"cube_side": [Vector3(0, 0.1, 64), Vector3(0, 0, -1)],
	"cube_front": [Vector3(8, 0.1, 64), Vector3(0, 0, -1)],
	"angle45": [Vector3(16, 0.1, 56), Vector3(0, 0, -1)],
	"angle70": [Vector3(23, 0.1, 56), Vector3(0, 0, -1)],
	"pole": [Vector3(30, 0.1, 56), Vector3(0, 0, -1)],
	"corner": [Vector3(36, 0.1, 56), Vector3(0, 0, -1)],
	"corridor": [Vector3(43, 0.1, 58), Vector3(0, 0, -1)],
}

var _prev_lake: Callable


func _ready() -> void:
	_prev_lake = WaterQuery.lake_fn
	WaterQuery.lake_fn = func(_x: float, _z: float) -> float: return WaterQuery.NO_WATER   # no water on this map
	_build()
	if Engine.is_editor_hint() or get_viewport() is SubViewport:   # menu preview: geometry only
		return
	_add_spawns()
	if PP.is_dev():
		add_child(TestPanel.new())


func _exit_tree() -> void:
	WaterQuery.lake_fn = _prev_lake


func _add_spawns() -> void:
	var sp := Node3D.new()
	sp.name = "SpawnPoints"
	add_child(sp)
	for k in 4:
		var m := Marker3D.new()
		m.position = Vector3(-4.5 + k * 3.0, 0.3, 14.0)
		m.add_to_group("spawn_point")
		sp.add_child(m)


func _box(size: Vector3, pos: Vector3, color: Color, rot := Vector3.ZERO) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	body.rotation_degrees = rot
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	shape.shape = bs
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.9
	bm.material = mat
	mesh.mesh = bm
	body.add_child(mesh)
	add_child(body)


func _sign(text: String, pos: Vector3) -> void:
	var l := Label3D.new()
	l.text = text
	l.position = pos
	l.font_size = 96
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.outline_size = 16
	add_child(l)


## A flight going toward -Z from `foot`, with a landing on top.
func _stairs(foot: Vector3, count: int, rise: float, run: float, width: float) -> void:
	for i in count:
		var h: float = rise * (i + 1)
		_box(Vector3(width, h, run), foot + Vector3(0, h * 0.5, -run * (i + 0.5)), Color(0.62, 0.62, 0.66))
	var top: float = rise * count
	_box(Vector3(width, top, 3.0), foot + Vector3(0, top * 0.5, -run * count - 1.5), Color(0.55, 0.55, 0.6))


func _build() -> void:
	_box(Vector3(150, 1, 150), Vector3(0, -0.5, 0), Color(0.34, 0.37, 0.35))
	for i in range(-70, 71, 5):   # 5 m grid on the floor: distances are easy to read
		for flat in [Vector3(150, 0.004, 0.05), Vector3(0.05, 0.004, 150)]:
			var line := MeshInstance3D.new()
			var lm := BoxMesh.new()
			lm.size = flat
			line.mesh = lm
			line.position = Vector3(0, 0.002, i) if flat.x > 1.0 else Vector3(i, 0.002, 0)
			add_child(line)

	# stairs: 3 flights of 3 m, gentle / normal / steep steps
	_stairs(Vector3(6, 0, -7), 20, 0.15, 0.30, 3.0)
	_stairs(Vector3(12, 0, -8), 15, 0.20, 0.34, 3.0)
	_stairs(Vector3(18, 0, -9), 10, 0.30, 0.38, 3.0)
	_sign("سلالم", Vector3(12, 5.0, -10))
	# ramp from the floor up to a 4 m platform
	_box(Vector3(4, 0.3, 12.65), Vector3(24, 1.86, -8.0), Color(0.55, 0.45, 0.35), Vector3(18.4, 0, 0))
	_box(Vector3(4, 4.0, 4), Vector3(24, 2.0, -16), Color(0.5, 0.4, 0.32))
	_box(Vector3(4, 0.3, 8), Vector3(29, 1.85, -6), Color(0.55, 0.45, 0.35), Vector3(30, 0, 0))
	_sign("منحدرات", Vector3(26, 6.0, -12))
	# walls, a door opening and pillars
	_box(Vector3(6, 3, 0.4), Vector3(-14, 1.5, -8), Color(0.62, 0.42, 0.32))
	_box(Vector3(2.5, 3, 0.3), Vector3(-23.2, 1.5, -8), Color(0.62, 0.42, 0.32))
	_box(Vector3(2.5, 3, 0.3), Vector3(-19.5, 1.5, -8), Color(0.62, 0.42, 0.32))
	_box(Vector3(6.2, 0.4, 0.3), Vector3(-21.35, 3.2, -8), Color(0.62, 0.42, 0.32))
	for k in 5:
		_box(Vector3(0.45, 3, 0.45), Vector3(-24 + k * 3.0, 1.5, -15), Color(0.7, 0.7, 0.72))
	_sign("جدران وأعمدة", Vector3(-18, 4.5, -10))
	# ledges to climb / hang from / drop off
	var x := -20.0
	for h in [0.5, 1.0, 1.5, 2.0, 2.5, 3.0]:
		_box(Vector3(3, h, 3), Vector3(x, h * 0.5, -28), Color(0.3, 0.45, 0.6))
		_sign("%.1f م" % h, Vector3(x, h + 0.6, -28))
		x += 4.0
	_stairs(Vector3(10, 0, -24), 40, 0.2, 0.32, 3.0)   # 8 m tower
	_sign("برج 8 م", Vector3(10, 9.6, -38))
	# obstacle boxes everywhere (same every time), the middle of the map stays flat
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261222
	var placed := 0
	while placed < 110:
		var p := Vector3(rng.randf_range(-55, 55), 0, rng.randf_range(-55, 55))
		if p.z > 24.0 or (absf(p.x) < 32.0 and p.z > -44.0 and p.z < 24.0) or (p.x > -45.0 and p.x < -20.0 and p.z > 5.0):
			continue
		var s := Vector3(rng.randf_range(0.4, 2.0), rng.randf_range(0.2, 1.4), rng.randf_range(0.4, 2.0))
		_box(s, p + Vector3(0, s.y * 0.5, 0), Color.from_hsv(rng.randf(), 0.45, 0.75), Vector3(0, rng.randf_range(0, 90), 0))
		placed += 1
	# a few low ones near the start: trip / step-up tests
	for k in 6:
		_box(Vector3(0.8, 0.15 + 0.1 * k, 0.8), Vector3(-9 + k * 1.6, (0.15 + 0.1 * k) * 0.5, 5), Color(0.85, 0.65, 0.2))
	_sign("ساحة مفتوحة", Vector3(-30, 2.5, 20))
	_slide_area()


## A platform with a 16 m ramp going down toward -Z. angle in degrees.
func _slide_ramp(x: float, angle: float) -> void:
	var run: float = 16.0
	var h: float = run * tan(deg_to_rad(angle))
	var thick: float = 0.3
	var mid := Vector3(x, h * 0.5 - thick * 0.5 / cos(deg_to_rad(angle)), 58.0)   # top face from (z 50, y 0) to (z 66, y h)
	_box(Vector3(4, thick, run / cos(deg_to_rad(angle))), mid, Color(0.55, 0.45, 0.35), Vector3(-angle, 0, 0))
	_box(Vector3(4, h, 5), Vector3(x, h * 0.5, 68.5), Color(0.5, 0.4, 0.32))


func _cube(a: Vector3, b: Vector3, speed: float, size := Vector3(1.2, 1.2, 1.2)) -> void:
	var cube := MovingCube.new()
	cube.from = a
	cube.to = b
	cube.speed = speed
	cube.position = a
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	shape.shape = bs
	cube.add_child(shape)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.9, 0.2, 0.15)
	bm.material = mat
	mesh.mesh = bm
	cube.add_child(mesh)
	add_child(cube)


func _slide_area() -> void:
	var wall := Color(0.62, 0.42, 0.32)
	_slide_ramp(-30, 10.0)
	_slide_ramp(-24, 20.0)
	_slide_ramp(-18, 35.0)
	_slide_ramp(-11, 20.0)
	_box(Vector3(4, 3, 0.4), Vector3(-11, 1.5, 47), wall)
	_sign("منحدر 10", Vector3(-30, 5.0, 68))
	_sign("منحدر 20", Vector3(-24, 8.0, 68))
	_sign("منحدر 35", Vector3(-18, 13.5, 68))
	_sign("منحدر وجدار", Vector3(-11, 8.0, 68))
	# cubes crossing the lane (different speeds), and one coming at the player
	_cube(Vector3(-3, 0.6, 56), Vector3(3, 0.6, 56), 6.0)
	_cube(Vector3(3, 0.6, 50), Vector3(-3, 0.6, 50), 10.0)
	_sign("مكعبات من الجنب", Vector3(0, 3.0, 56))
	_cube(Vector3(8, 0.6, 40), Vector3(8, 0.6, 58), 8.0)
	_sign("مكعب من قدام", Vector3(8, 3.0, 56))
	# walls at an angle, a thin pole a bit to one side, half a wall
	_box(Vector3(4, 3, 0.4), Vector3(16, 1.5, 50), wall, Vector3(0, 45, 0))
	_sign("جدار 45", Vector3(16, 4.0, 50))
	_box(Vector3(4, 3, 0.4), Vector3(23, 1.5, 50), wall, Vector3(0, 70, 0))
	_sign("جدار 70", Vector3(23, 4.0, 50))
	_box(Vector3(0.25, 3, 0.25), Vector3(30.25, 1.5, 50), Color(0.7, 0.7, 0.72))
	_sign("عمود", Vector3(30, 4.0, 50))
	_box(Vector3(2, 3, 0.4), Vector3(37.1, 1.5, 50), wall)
	_sign("زاوية", Vector3(36, 4.0, 50))
	# narrow corridor: walk along it to test the hand (60 %)
	for side in [-1.0, 1.0]:
		for k in 4:   # separate pieces with gaps: every piece is a new decision
			_box(Vector3(0.3, 2.5, 2.0), Vector3(43 + side * 0.85, 1.25, 54 - k * 4.0), wall)
	_sign("ممر اليد", Vector3(43, 3.5, 56))
