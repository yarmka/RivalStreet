extends Node3D
## حالة كهرباء الهوندا (ما عندها شاشة): الإبرة تتحرك من MotoRig.set_state، وهنا التشغيل ولمبات العداد.
## اللمبات هي نقاط المجسم نفسه (gauge_lamp_*) والعقرب، وتنوّر بخامتها. القيم يضبطها MotoLights و MotoSystem.

const DOTS := ["neutral", "oil", "engine", "fuel", "temp", "high_beam", "turn"]

var is_on := false
var rpm := 0.0     # يقرأها MotoSound
var gear := 0
var lights_on := false
var high_beam := false
var turn_left := false
var turn_right := false
var engine_fault := false
var _blink := 0.0

var _lamps := {}   # الاسم -> MeshInstance3D


func _ready() -> void:
	for n in DOTS + ["needle"]:
		var part: String = "gauge_needle" if n == "needle" else "gauge_lamp_" + n
		var mi := get_parent().find_child(part, true, false) as MeshInstance3D
		if mi != null:
			_lamps[n] = mi


func _process(_delta: float) -> void:
	var lit := is_on and lights_on
	for n in _lamps:
		var e := 2.0 if lit else 0.0
		match n:
			"needle":
				e = 1.2 if lit else 0.0
			"neutral":   # ظهورها يتحكم فيه MotoRig
				e = 2.5 if is_on else 0.0
			"high_beam":
				if is_on and high_beam:
					e = 4.0
			"turn":
				if is_on and (turn_left or turn_right):
					e = 4.0 if _blink < MotoLights.BLINK * 0.5 else 0.0
			"engine":
				if is_on and engine_fault:
					e = 4.0
		MotoLights.own_glow(_lamps[n], e)


func power_on() -> void:
	is_on = true


func power_off() -> void:
	is_on = false


func set_readings(_kmh: float, new_rpm: float, new_gear: int) -> void:
	rpm = new_rpm
	gear = new_gear
