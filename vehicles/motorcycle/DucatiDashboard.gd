class_name DucatiDashboard
extends Node3D
## طبلون مضيء لدوكاتي XDiavel. ضعه ابن لمجسم الدراجة (نفس الموضع، بدون إزاحة).
## تحديث القراءات: dash.set_readings(speed, rpm, gear)

const MAX_RPM := 11000.0
const REDLINE := 9500.0
const DIR := "res://vehicles/motorcycle/dash_icons/"
const COLORS := {
	"neutral": Color(0.2, 1.0, 0.35), "turn_left": Color(0.2, 1.0, 0.35), "turn_right": Color(0.2, 1.0, 0.35),
	"oil": Color(1.0, 0.1, 0.06), "battery": Color(1.0, 0.1, 0.06), "warning": Color(1.0, 0.45, 0.02),
	"fuel": Color(1.0, 0.62, 0.03), "engine": Color(1.0, 0.62, 0.03), "abs": Color(1.0, 0.62, 0.03),
	"lights": Color(0.2, 1.0, 0.4), "traction": Color(1.0, 0.62, 0.03), "high_beam": Color(0.1, 0.5, 1.0),
	"side_stand": Color(1.0, 0.1, 0.06),
}

@export var start_on := true
@export_range(0.5, 2.5) var brightness := 1.25

var speed := 0.0
var rpm := 0.0
var gear := 0
var fuel := 0.8
var engine_temp := 82.0
var odometer := 1248.0
var ride_mode := "TOURING"
var turn_left := false
var turn_right := false
var high_beam := false
var lights_on := true
var side_stand := false
var abs_fault := false
var traction_active := false
var engine_fault := false
var engine_running := true

var shown_speed := 0.0
var shown_rpm := 0.0
var boot := 0.0  ## ثواني من لحظة التشغيل
var is_on := false

var _view: SubViewport
var _screen: Control
var _screen_mat: StandardMaterial3D
var _lamps := {}
var _redraw := 0.0
var _blink := 0.0

var SCREEN := PackedVector3Array([Vector3(0.04028, 1.01336, 0.31185), Vector3(-0.03572, 1.01342, 0.31181), Vector3(-0.03572, 0.98550, 0.27580), Vector3(0.04028, 0.98544, 0.27585)])
var ICONS := {
	"neutral": PackedVector3Array([Vector3(0.05595, 1.01468, 0.31253), Vector3(0.04950, 1.01444, 0.31271), Vector3(0.04950, 1.01056, 0.30756), Vector3(0.05595, 1.01081, 0.30738)]),
	"turn_left": PackedVector3Array([Vector3(0.05695, 1.00931, 0.30531), Vector3(0.04939, 1.00903, 0.30552), Vector3(0.04939, 1.00444, 0.29952), Vector3(0.05695, 1.00471, 0.29931)]),
	"oil": PackedVector3Array([Vector3(0.05550, 1.00085, 0.29499), Vector3(0.04861, 1.00087, 0.29497), Vector3(0.04861, 0.99641, 0.28970), Vector3(0.05550, 0.99639, 0.28972)]),
	"warning": PackedVector3Array([Vector3(-0.04461, 1.01466, 0.31130), Vector3(-0.05083, 1.01316, 0.31242), Vector3(-0.05083, 1.01105, 0.30623), Vector3(-0.04461, 1.01255, 0.30510)]),
	"turn_right": PackedVector3Array([Vector3(-0.04394, 1.00926, 0.30507), Vector3(-0.05150, 1.00932, 0.30502), Vector3(-0.05150, 1.00452, 0.29918), Vector3(-0.04394, 1.00446, 0.29922)]),
	"battery": PackedVector3Array([Vector3(-0.04294, 1.00092, 0.29424), Vector3(-0.04983, 1.00058, 0.29449), Vector3(-0.04983, 0.99596, 0.28935), Vector3(-0.04294, 0.99631, 0.28909)]),
	"fuel": PackedVector3Array([Vector3(0.03883, 1.05727, 0.36823), Vector3(0.03150, 1.05733, 0.36818), Vector3(0.03150, 1.04925, 0.36508), Vector3(0.03883, 1.04919, 0.36512)]),
	"engine": PackedVector3Array([Vector3(0.02739, 1.05766, 0.36822), Vector3(0.01961, 1.05768, 0.36820), Vector3(0.01961, 1.04903, 0.36496), Vector3(0.02739, 1.04901, 0.36498)]),
	"abs": PackedVector3Array([Vector3(0.01695, 1.05769, 0.36819), Vector3(0.00917, 1.05769, 0.36819), Vector3(0.00917, 1.04900, 0.36499), Vector3(0.01695, 1.04900, 0.36499)]),
	"lights": PackedVector3Array([Vector3(0.00572, 1.05756, 0.36815), Vector3(-0.00183, 1.05756, 0.36815), Vector3(-0.00183, 1.04912, 0.36503), Vector3(0.00572, 1.04912, 0.36503)]),
	"traction": PackedVector3Array([Vector3(-0.00528, 1.05744, 0.36810), Vector3(-0.01261, 1.05744, 0.36810), Vector3(-0.01261, 1.04925, 0.36508), Vector3(-0.00528, 1.04926, 0.36507)]),
	"high_beam": PackedVector3Array([Vector3(-0.01505, 1.05752, 0.36818), Vector3(-0.02261, 1.05747, 0.36821), Vector3(-0.02261, 1.04912, 0.36504), Vector3(-0.01505, 1.04916, 0.36500)]),
	"side_stand": PackedVector3Array([Vector3(-0.02539, 1.05758, 0.36827), Vector3(-0.03317, 1.05747, 0.36836), Vector3(-0.03317, 1.04889, 0.36507), Vector3(-0.02539, 1.04901, 0.36498)]),
}
var PANEL_L := PackedVector3Array([Vector3(0.05729, 0.97988, 0.33832), Vector3(0.05592, 0.97166, 0.32655), Vector3(0.05511, 0.98617, 0.33190), Vector3(0.05872, 1.01135, 0.31614), Vector3(0.05872, 1.01154, 0.31442), Vector3(0.05690, 1.01295, 0.31494), Vector3(0.05690, 1.01295, 0.31494), Vector3(0.05872, 1.01154, 0.31442), Vector3(0.05872, 1.01242, 0.31005), Vector3(0.05690, 1.01295, 0.31494), Vector3(0.05872, 1.01242, 0.31005), Vector3(0.05499, 1.01482, 0.31353), Vector3(0.05076, 1.01465, 0.31366), Vector3(0.04672, 1.00779, 0.30495), Vector3(0.04672, 1.01453, 0.31376), Vector3(0.04672, 0.99455, 0.28818), Vector3(0.04672, 0.99462, 0.28827), Vector3(0.05829, 0.99458, 0.28831), Vector3(0.04672, 0.99455, 0.28818), Vector3(0.05829, 0.99458, 0.28831), Vector3(0.05823, 0.99451, 0.28821), Vector3(0.05829, 0.99458, 0.28831), Vector3(0.04672, 0.99462, 0.28827), Vector3(0.04672, 0.99968, 0.29424), Vector3(0.05829, 0.99458, 0.28831), Vector3(0.04672, 0.99968, 0.29424), Vector3(0.05872, 1.00749, 0.30355), Vector3(0.05829, 0.99458, 0.28831), Vector3(0.05872, 1.00749, 0.30355), Vector3(0.05872, 0.99615, 0.29017), Vector3(0.05872, 1.00749, 0.30355), Vector3(0.04672, 0.99968, 0.29424), Vector3(0.04672, 1.00779, 0.30495), Vector3(0.05872, 1.00749, 0.30355), Vector3(0.04672, 1.00779, 0.30495), Vector3(0.05076, 1.01465, 0.31366), Vector3(0.05872, 1.00749, 0.30355), Vector3(0.05076, 1.01465, 0.31366), Vector3(0.05499, 1.01482, 0.31353), Vector3(0.05872, 1.00749, 0.30355), Vector3(0.05499, 1.01482, 0.31353), Vector3(0.05872, 1.01242, 0.31005), Vector3(0.05823, 0.99451, 0.28821), Vector3(0.05829, 0.99458, 0.28831), Vector3(0.05826, 0.99449, 0.28823), Vector3(0.05826, 0.99449, 0.28823), Vector3(0.05829, 0.99458, 0.28831), Vector3(0.05845, 0.99437, 0.28832), Vector3(0.05845, 0.99437, 0.28832), Vector3(0.05829, 0.99458, 0.28831), Vector3(0.05872, 0.99497, 0.28928), Vector3(0.05845, 0.99437, 0.28832), Vector3(0.05872, 0.99497, 0.28928), Vector3(0.05872, 0.99415, 0.28849), Vector3(0.05872, 0.99497, 0.28928), Vector3(0.05829, 0.99458, 0.28831), Vector3(0.05872, 0.99615, 0.29017), Vector3(0.05729, 0.97988, 0.33832), Vector3(0.05511, 0.98617, 0.33190), Vector3(0.05563, 0.98380, 0.33680), Vector3(0.05729, 0.97988, 0.33832), Vector3(0.05563, 0.98380, 0.33680), Vector3(0.05677, 0.98081, 0.33905), Vector3(0.05563, 0.98380, 0.33680), Vector3(0.05511, 0.98617, 0.33190), Vector3(0.05101, 0.98815, 0.33354), Vector3(0.05820, 0.98053, 0.33926), Vector3(0.05729, 0.97988, 0.33832), Vector3(0.05801, 0.98060, 0.33920), Vector3(0.05801, 0.98060, 0.33920), Vector3(0.05729, 0.97988, 0.33832), Vector3(0.05677, 0.98081, 0.33905), Vector3(0.05511, 0.98617, 0.33190), Vector3(0.05798, 0.98107, 0.32231), Vector3(0.04862, 0.98870, 0.33313), Vector3(0.05511, 0.98617, 0.33190), Vector3(0.04862, 0.98870, 0.33313), Vector3(0.05101, 0.98815, 0.33354)])
var PANEL_R := PackedVector3Array([Vector3(-0.05264, 1.00997, 0.30649), Vector3(-0.04846, 0.99458, 0.28831), Vector3(-0.05394, 0.99953, 0.30073), Vector3(-0.05264, 1.00997, 0.30649), Vector3(-0.05394, 0.99953, 0.30073), Vector3(-0.05394, 1.00866, 0.30759), Vector3(-0.05394, 0.99953, 0.30073), Vector3(-0.04846, 0.99458, 0.28831), Vector3(-0.04862, 0.99437, 0.28832), Vector3(-0.05394, 0.99953, 0.30073), Vector3(-0.04862, 0.99437, 0.28832), Vector3(-0.05380, 0.99013, 0.29150), Vector3(-0.05394, 0.99953, 0.30073), Vector3(-0.05380, 0.99013, 0.29150), Vector3(-0.05394, 0.99054, 0.29210), Vector3(-0.04862, 0.99437, 0.28832), Vector3(-0.04846, 0.99458, 0.28831), Vector3(-0.04843, 0.99449, 0.28823), Vector3(-0.04843, 0.99449, 0.28823), Vector3(-0.04846, 0.99458, 0.28831), Vector3(-0.04840, 0.99451, 0.28821), Vector3(-0.04818, 0.98060, 0.33920), Vector3(-0.04747, 0.97988, 0.33832), Vector3(-0.04837, 0.98053, 0.33926), Vector3(-0.04747, 0.97988, 0.33832), Vector3(-0.04818, 0.98060, 0.33920), Vector3(-0.04694, 0.98081, 0.33905), Vector3(-0.04421, 0.98306, 0.33736), Vector3(-0.04747, 0.97988, 0.33832), Vector3(-0.04694, 0.98081, 0.33905), Vector3(-0.04747, 0.97988, 0.33832), Vector3(-0.04421, 0.98306, 0.33736), Vector3(-0.04194, 0.98679, 0.33456), Vector3(-0.04747, 0.97988, 0.33832), Vector3(-0.04194, 0.98679, 0.33456), Vector3(-0.04194, 0.98775, 0.33321), Vector3(-0.04747, 0.97988, 0.33832), Vector3(-0.04194, 0.98775, 0.33321), Vector3(-0.04522, 0.98617, 0.33190), Vector3(-0.05264, 1.00997, 0.30649), Vector3(-0.05394, 1.00866, 0.30759), Vector3(-0.05394, 1.00758, 0.31296), Vector3(-0.05264, 1.00997, 0.30649), Vector3(-0.05394, 1.00758, 0.31296), Vector3(-0.04701, 1.01295, 0.31494), Vector3(-0.05264, 1.00997, 0.30649), Vector3(-0.04701, 1.01295, 0.31494), Vector3(-0.04510, 1.01482, 0.31353), Vector3(-0.04701, 1.01295, 0.31494), Vector3(-0.05394, 1.00758, 0.31296), Vector3(-0.05394, 1.00722, 0.31637), Vector3(-0.04701, 1.01295, 0.31494), Vector3(-0.05394, 1.00722, 0.31637), Vector3(-0.05206, 1.00854, 0.31825), Vector3(-0.04815, 0.98107, 0.32231), Vector3(-0.04747, 0.97988, 0.33832), Vector3(-0.04522, 0.98617, 0.33190), Vector3(-0.05394, 0.99054, 0.29210), Vector3(-0.05380, 0.99013, 0.29150), Vector3(-0.05394, 0.98939, 0.29206), Vector3(-0.04194, 1.01470, 0.31363), Vector3(-0.04194, 1.00299, 0.29818), Vector3(-0.05264, 1.00997, 0.30649), Vector3(-0.04194, 1.01470, 0.31363), Vector3(-0.05264, 1.00997, 0.30649), Vector3(-0.04510, 1.01482, 0.31353), Vector3(-0.05264, 1.00997, 0.30649), Vector3(-0.04194, 1.00299, 0.29818), Vector3(-0.04194, 0.99460, 0.28829), Vector3(-0.05264, 1.00997, 0.30649), Vector3(-0.04194, 0.99460, 0.28829), Vector3(-0.04846, 0.99458, 0.28831), Vector3(-0.04846, 0.99458, 0.28831), Vector3(-0.04194, 0.99460, 0.28829), Vector3(-0.04194, 0.99453, 0.28820), Vector3(-0.04846, 0.99458, 0.28831), Vector3(-0.04194, 0.99453, 0.28820), Vector3(-0.04840, 0.99451, 0.28821), Vector3(-0.04522, 0.98617, 0.33190), Vector3(-0.04194, 0.98775, 0.33321), Vector3(-0.04194, 0.98610, 0.32945), Vector3(-0.04522, 0.98617, 0.33190), Vector3(-0.04194, 0.98610, 0.32945), Vector3(-0.04815, 0.98107, 0.32231)])
var PANEL_TOP := PackedVector3Array([Vector3(0.03585, 1.04667, 0.36465), Vector3(0.01553, 1.05859, 0.36905), Vector3(0.04072, 1.05839, 0.36919), Vector3(0.03585, 1.04667, 0.36465), Vector3(0.04072, 1.05839, 0.36919), Vector3(0.04072, 1.04663, 0.36468), Vector3(0.01553, 1.05859, 0.36905), Vector3(0.03585, 1.04667, 0.36465), Vector3(-0.02600, 1.04667, 0.36465), Vector3(0.01553, 1.05859, 0.36905), Vector3(-0.02600, 1.04667, 0.36465), Vector3(-0.00561, 1.05859, 0.36905), Vector3(-0.00561, 1.05859, 0.36905), Vector3(-0.02600, 1.04667, 0.36465), Vector3(-0.03115, 1.04663, 0.36468), Vector3(-0.00561, 1.05859, 0.36905), Vector3(-0.03115, 1.04663, 0.36468), Vector3(-0.03115, 1.05839, 0.36920), Vector3(-0.03115, 1.05839, 0.36920), Vector3(-0.03115, 1.04663, 0.36468), Vector3(-0.03240, 1.04657, 0.36472), Vector3(-0.03115, 1.05839, 0.36920), Vector3(-0.03240, 1.04657, 0.36472), Vector3(-0.03572, 1.05433, 0.36786), Vector3(-0.03115, 1.05839, 0.36920), Vector3(-0.03572, 1.05433, 0.36786), Vector3(-0.03572, 1.05774, 0.36917), Vector3(-0.03115, 1.05839, 0.36920), Vector3(-0.03572, 1.05774, 0.36917), Vector3(-0.03523, 1.05821, 0.36933), Vector3(-0.03523, 1.05821, 0.36933), Vector3(-0.03572, 1.05774, 0.36917), Vector3(-0.03572, 1.05760, 0.36978), Vector3(-0.03539, 1.04610, 0.36508), Vector3(-0.03572, 1.04870, 0.36600), Vector3(-0.03572, 1.05433, 0.36786), Vector3(-0.03539, 1.04610, 0.36508), Vector3(-0.03572, 1.05433, 0.36786), Vector3(-0.03240, 1.04657, 0.36472)])


func _ready() -> void:
	_view = SubViewport.new()
	_view.size = Vector2i(640, 384)
	_view.disable_3d = true
	_view.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_view)
	_screen = preload("res://vehicles/motorcycle/DashboardScreen.gd").new()
	_screen.dash = self
	_screen.size = Vector2(640, 384)
	_view.add_child(_screen)

	# أغطية سوداء تخفي الأيقونات المرسومة على الخامة الأصلية
	var black := _material(null, Color(0.012, 0.014, 0.017))
	for q in [PANEL_L, PANEL_R, PANEL_TOP]:
		_patch(q, black)
	_screen_mat = _material(_view.get_texture(), Color.BLACK)
	_quad(SCREEN, _screen_mat)

	for id in ICONS:
		var q: PackedVector3Array = ICONS[id]
		var icon := _material(load(DIR + id + ".png"), Color.BLACK)
		icon.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		icon.render_priority = 2
		_quad(q, icon)
		var halo := _material(load(DIR + "halo.png"), Color.BLACK)
		halo.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		halo.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		halo.render_priority = 3
		var glow := _quad(_grow(q, 2.1), halo)
		_lamps[id] = [icon, halo, glow]

	if start_on:
		power_on()
	else:
		power_off()


func power_on() -> void:
	is_on = true
	boot = 0.0
	shown_speed = 0.0
	shown_rpm = 0.0
	set_process(true)


func power_off() -> void:
	is_on = false
	set_process(false)
	_screen_mat.albedo_color = Color.BLACK
	for id in _lamps:
		_set_lamp(id, false)


func set_readings(new_speed: float, new_rpm: float, new_gear: int) -> void:
	speed = maxf(new_speed, 0.0)
	rpm = clampf(new_rpm, 0.0, MAX_RPM)
	gear = clampi(new_gear, 0, 6)


func _process(delta: float) -> void:
	boot += delta
	odometer += speed * delta / 3600.0
	_blink = fmod(_blink + delta, 0.7)

	# استعراض المؤشرات عند التشغيل: العدادات تطلع للنهاية وترجع
	var sweeping := boot >= 0.35 and boot < 1.5
	if sweeping:
		var k := sin((boot - 0.35) / 1.15 * PI)
		shown_rpm = MAX_RPM * k
		shown_speed = 299.0 * k
	elif boot >= 1.5:
		var f := 1.0 - exp(-delta * 14.0)
		shown_rpm = lerpf(shown_rpm, rpm, f)
		shown_speed = lerpf(shown_speed, speed, f)

	var level := clampf(boot / 0.25, 0.0, 1.0) * brightness
	_screen_mat.albedo_color = Color(level, level, level)

	var blink := _blink < 0.35
	var test := boot < 1.7
	var states := {
		"neutral": gear == 0, "turn_left": turn_left and blink, "turn_right": turn_right and blink,
		"oil": not engine_running, "battery": not engine_running,
		"warning": engine_temp > 108.0 or (rpm >= REDLINE and fmod(boot, 0.16) < 0.08),
		"fuel": fuel < 0.18, "engine": engine_fault, "abs": abs_fault or speed < 5.0,
		"lights": lights_on, "traction": traction_active and fmod(boot, 0.2) < 0.1,
		"high_beam": high_beam, "side_stand": side_stand,
	}
	for id in _lamps:
		_set_lamp(id, test or states[id])

	_redraw -= delta
	if _redraw <= 0.0:  # 30 إطار بالثانية تكفي وتوفر أداء الجوال
		_redraw = 1.0 / 30.0
		_screen.queue_redraw()
		_view.render_target_update_mode = SubViewport.UPDATE_ONCE


func _set_lamp(id: String, on: bool) -> void:
	var icon: StandardMaterial3D = _lamps[id][0]
	var halo: StandardMaterial3D = _lamps[id][1]
	var c: Color = COLORS[id]
	icon.albedo_color = Color(c.r * brightness, c.g * brightness, c.b * brightness) if on else Color(c.r * 0.09, c.g * 0.09, c.b * 0.09)
	halo.albedo_color = Color(c, 0.55)
	_lamps[id][2].visible = on


func _material(tex: Texture2D, color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = tex
	m.albedo_color = color
	return m


func _quad(q: PackedVector3Array, mat: Material) -> MeshInstance3D:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = q
	a[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
	a[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


## قطعة سوداء تلتصق بسطح الطبلون نفسه (قائمة مثلثات).
func _patch(tris: PackedVector3Array, mat: Material) -> void:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = tris
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _grow(q: PackedVector3Array, k: float) -> PackedVector3Array:
	var c := (q[0] + q[1] + q[2] + q[3]) / 4.0
	var n := (q[3] - q[0]).cross(q[1] - q[0]).normalized()
	if n.y < 0.0:
		n = -n
	var out := PackedVector3Array()
	for p in q:
		out.append(c + (p - c) * k + n * 0.0002)
	return out
