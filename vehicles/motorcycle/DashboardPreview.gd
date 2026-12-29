extends Node3D
## معاينة الطبلون: افتح DashboardPreview.tscn واضغط F6. المسافة تطفي وتشغل.

var _dash: DucatiDashboard
var _t := 0.0


func _ready() -> void:
	var bike: Node3D = load("res://vehicles/motorcycle/DucatiBike.tscn").instantiate()
	add_child(bike)
	_dash = bike.get_node("Dashboard")
	# المجسم فيه أشعة وتوهج لمبات كمساحات ثابتة: تُخفى هنا
	for n in bike.find_children("fx_*", "", true, false):
		n.hide()

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.015, 0.018, 0.03)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.35, 0.4, 0.55)
	env.ambient_light_energy = 0.6
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_hdr_threshold = 0.95
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.light_energy = 0.35
	add_child(sun)

	var cam := Camera3D.new()
	cam.fov = 40.0
	cam.near = 0.01
	add_child(cam)
	cam.look_at_from_position(Vector3(0, 1.21, 0.075), Vector3(0, 0.995, 0.34), Vector3.UP)
	cam.current = true


func _process(delta: float) -> void:
	_t += delta
	if _t < 2.0:
		return
	var p := fmod(_t - 2.0, 14.0) / 14.0
	var speed := 210.0 * sin(p * PI)
	var gear := clampi(int(speed / 36.0) + 1, 1, 6) if speed > 3.0 else 0
	var rpm := 1300.0 + 8600.0 * fmod(speed, 36.0) / 36.0
	_dash.set_readings(speed, rpm, gear)
	_dash.turn_left = p > 0.15 and p < 0.35
	_dash.turn_right = p > 0.6 and p < 0.8
	_dash.high_beam = p > 0.4 and p < 0.7


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_accept"):
		if _dash.is_on:
			_dash.power_off()
		else:
			_dash.power_on()
