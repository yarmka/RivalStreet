class_name MotoLights
extends Node
## أضواء الدوكاتي: أمامي (نهاري/واطي/عالي)، خلفي وفرامل، إشارات، وتلقائي مع الليل والنهار.
## تشتغل فقط والعداد شغال. اللمبة اللي تنكسر أو تنفصل ما تنوّر.

enum Mode { AUTO, LOW, HIGH, OFF }

const TreeFind = preload("res://world/TreeFind.gd")
const BLINK := 0.7             # ثانية للومضة الكاملة

const DRL := ["headlight_drl_ring", "headlight_center_strip", "headlight_lens"]
const LOW := ["headlight_lower_led"]
const HIGH := ["headlight_upper_led", "headlight_side_led_R", "headlight_side_led_L"]
const TAIL := ["tail_position_light_R", "tail_position_light_L", "tail_outer_glow_R", "tail_outer_glow_L", "tail_center_light", "tail_light_base"]
const BRAKE := ["brake_light_R", "brake_light_L", "tail_brake_lens"]
const SIG_L := ["turn_signal_front_L", "turn_signal_rear_L", "turn_lens_frontL", "turn_lens_rearL"]
const SIG_R := ["turn_signal_front_R", "turn_signal_rear_R", "turn_lens_frontR", "turn_lens_rearR"]

var mode: Mode = Mode.AUTO
var braking := false
var turn := 0                  # -1 يسار، +1 يمين، 0 مطفية
var rig: MotoRig
var damage: MotoDamage

var _parts := {}               # اسم القطعة -> MeshInstance3D
static var _glows := {}        # [خامة القطعة، القوة] -> نسختها المنوّرة
var _beams: Array[Node3D] = []
var _head: SpotLight3D
var _rear: OmniLight3D
var _white: StandardMaterial3D
var _red: StandardMaterial3D
var _red_bright: StandardMaterial3D
var _amber: StandardMaterial3D
var _night := false
var _night_t := 0.0
var _phase := 0.0


func setup(moto_rig: MotoRig, dmg: MotoDamage) -> void:
	rig = moto_rig
	damage = dmg
	for list in [DRL, LOW, HIGH, TAIL, BRAKE, SIG_L, SIG_R]:
		for n in list:
			var mi := rig.model.find_child(String(n), true, false) as MeshInstance3D
			if mi != null:
				_parts[n] = mi
	for n in rig.model.find_children("fx_headlight*", "Node3D", true, false):
		_beams.append(n as Node3D)
		_additive(n as MeshInstance3D)
		(n as Node3D).visible = false
	_white = _glow(Color(0.95, 0.97, 1.0), 3.0)
	_red = _glow(Color(1.0, 0.03, 0.02), 1.2)
	_red_bright = _glow(Color(1.0, 0.05, 0.03), 4.0)
	_amber = _glow(Color(1.0, 0.5, 0.0), 3.5)
	_head = SpotLight3D.new()
	_head.position = Vector3(0.0, 0.95, 0.75)
	_head.visible = false
	rig.lean_node.add_child(_head)
	_rear = OmniLight3D.new()
	_rear.position = Vector3(0.0, 0.75, -1.05)
	_rear.light_color = Color(1.0, 0.08, 0.04)
	_rear.omni_range = 3.0
	_rear.visible = false
	rig.lean_node.add_child(_rear)


## خامة الأشعة في المجسم خلفيتها سوداء وتجي معتمة (مربع أسود قدام الكشاف): نخليها تنجمع على المشهد.
func _additive(mi: MeshInstance3D) -> void:
	if mi == null:
		return
	var src := mi.mesh.surface_get_material(0) as BaseMaterial3D
	if src == null:
		return
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.disable_fog = true
	m.albedo_texture = src.albedo_texture
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func cycle_mode() -> void:
	mode = ((mode + 1) % Mode.size()) as Mode


func toggle_turn(dir: int) -> void:
	turn = 0 if turn == dir else dir
	_phase = 0.0


func _glow(c: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = energy
	return m


func _lamp(list: Array, mat: Material) -> void:
	for n in list:
		var mi: Variant = _parts.get(n)
		if mi == null or not is_instance_valid(mi):
			continue
		# القطعة المنفصلة (طارت من الدراجة) تنطفي
		(mi as MeshInstance3D).material_override = mat if rig.model.is_ancestor_of(mi) else null


## ينوّر القطعة بخامتها من المجسم (نفس لونها ونقشتها). energy = 0 يرجعها طبيعية.
static func own_glow(mi: MeshInstance3D, energy: float) -> void:
	for s in mi.mesh.get_surface_count():
		var mat: BaseMaterial3D = null
		var src := mi.mesh.surface_get_material(s) as BaseMaterial3D
		if energy > 0.0 and src != null:
			var key := [src, energy]
			mat = _glows.get(key)
			if mat == null:
				mat = src.duplicate() as BaseMaterial3D
				mat.emission_enabled = true
				mat.emission = Color.WHITE
				mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				mat.emission_texture = src.albedo_texture
				mat.emission_energy_multiplier = energy
				_glows[key] = mat
		mi.set_surface_override_material(s, mat)


func _own(list: Array, energy: float) -> void:
	for n in list:
		var mi: Variant = _parts.get(n)
		if mi != null and is_instance_valid(mi):
			own_glow(mi, energy if rig.model.is_ancestor_of(mi) else 0.0)


func _process(delta: float) -> void:
	if rig == null or not is_instance_valid(rig):
		return
	_night_t -= delta
	if _night_t <= 0.0:
		_night_t = 1.0
		var day := TreeFind.find(get_tree(), "DayNightCycle")
		_night = day != null and bool(day.call("is_night"))
	var dash: Node = rig.model.get_node_or_null("Dashboard")
	var power := dash != null and bool(dash.get("is_on"))
	if not power:
		turn = 0
	_phase = fmod(_phase + delta, BLINK)
	var blink := _phase < BLINK * 0.5

	var broken := damage != null and is_instance_valid(damage) and damage.headlight_broken
	var low := power and (mode == Mode.LOW or mode == Mode.HIGH or (mode == Mode.AUTO and _night))
	var high := power and mode == Mode.HIGH
	var lamp_ok := not broken

	if rig.ducati:
		_lamp(DRL, _white if power and lamp_ok else null)
		_lamp(LOW, _white if low and lamp_ok else null)
		_lamp(HIGH, _white if high and lamp_ok else null)
		_lamp(TAIL, _red if low else null)
		_lamp(BRAKE, _red_bright if power and braking else null)
		_lamp(SIG_L, _amber if turn < 0 and blink else null)
		_lamp(SIG_R, _amber if turn > 0 and blink else null)
	else:   # الهوندا: عدساتها من المجسم تنوّر بخامتها
		_own(["headlight_lens"], (10.0 if high else 6.0) if low and lamp_ok else 0.0)
		_own(["tail_brake_lens"], 5.0 if power and braking else (1.2 if low else 0.0))
		_own(SIG_L, 3.0 if turn < 0 and blink else 0.0)
		_own(SIG_R, 3.0 if turn > 0 and blink else 0.0)

	for i in _beams.size():
		var glow := String(_beams[i].name).ends_with("glow")
		_beams[i].visible = lamp_ok and low and (glow or (_night and (high or i <= 2)))
	_head.visible = low and lamp_ok
	_head.spot_range = 65.0 if high else 28.0
	_head.spot_angle = 24.0 if high else 32.0
	_head.light_energy = 6.5 if high else 3.5
	_head.rotation_degrees = Vector3(-2.0 if high else -7.0, 180.0, 0.0)
	_rear.visible = power and (braking or (low and _night))
	_rear.light_energy = 1.6 if braking else 0.5

	if dash != null:
		dash.set("turn_left", turn < 0)
		dash.set("turn_right", turn > 0)
		dash.set("high_beam", high)
		dash.set("lights_on", low)
		dash.set("_blink", _phase)
