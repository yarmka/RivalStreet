class_name DroneVision
extends CanvasLayer
## Night vision + thermal imaging for the FPV drone camera. DroneView.gd owns it:  cycle()  = NORMAL -> NIGHT -> THERMAL -> NORMAL,  shutdown()  at the end of the flight.
##
## NIGHT:   post effect only (ui/drone_vision.gdshader mode 1): light amplification, green phosphor, grain.
## THERMAL: everything that gives off heat gets a marker material (unshaded, pure "heat" colour); the post shader (mode 2) turns the marker into
##          glowing red and the rest of the picture into a cold, dark blue-grey one:
##            people / players / living NPCs ..... red (heat 1.0)       corpses ........ darker red (cooling down, 0.55)
##            cars / traffic ..................... red (heat 0.95)      helicopters .... a little red (0.62)
##          Anything else can be made hot by adding its root node to the group "heat_source" (optional meta "heat" = 0.4 .. 1.0).
## The original materials are put back as soon as thermal vision is switched off (or the flight ends).

enum Mode { OFF, NIGHT, THERMAL }

const SHADER := "res://ui/drone_vision.gdshader"
const HOT_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_draw_opaque;
uniform float heat = 1.0;
void fragment() {
	float f = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 2.0);   // the edges are a little cooler than the middle
	ALBEDO = vec3(heat * (1.0 - 0.14 * f), 0.0, 1.0);
}
"""
## [group, heat]: later entries win when a node is in two groups (a corpse is cooler than a person).
const HEAT_GROUPS := [
	["heat_source", 1.0], ["player", 1.0], ["remote_player", 1.0], ["npc", 1.0],
	["cars", 0.95], ["traffic_cars", 0.95], ["helicopters", 0.62], ["heli_puppets", 0.62], ["npc_corpse", 0.55],
]
const SCAN_PERIOD := 0.45

var mode: int = Mode.OFF
var _rect: ColorRect
var _mat: ShaderMaterial
var _t := 0.0
var _amount := 0.0
var _scan_t := 0.0
var _hot_shader: Shader
var _hot_mats: Dictionary = {}   # heat (rounded) -> ShaderMaterial
var _applied: Dictionary = {}    # MeshInstance3D instance id -> {"mi": MeshInstance3D, "prev": Material, "heat": float}


func _ready() -> void:
	name = "DroneVision"
	layer = 7   # over the 3D picture, under the letterbox / jam layer (8), the HUD (9) and the touch buttons (10)
	var sh := ResourceTrace.load_res(SHADER) as Shader
	_rect = ColorRect.new()
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rect.color = Color.WHITE
	if sh != null:
		_mat = ShaderMaterial.new()
		_mat.shader = sh
		_rect.material = _mat
	_rect.visible = false
	add_child(_rect)
	set_process(false)


func label() -> String:
	match mode:
		Mode.NIGHT:
			return "NIGHT VISION"
		Mode.THERMAL:
			return "THERMAL"
	return "DAY"


## Next vision mode. Returns the new mode.
func cycle() -> int:
	set_mode((mode + 1) % 3)
	return mode


func set_mode(m: int) -> void:
	if m == mode:
		return
	var was_thermal := mode == Mode.THERMAL
	mode = m
	if was_thermal and mode != Mode.THERMAL:
		_restore_all()
	if mode == Mode.OFF or _mat == null:
		_rect.visible = false
		set_process(false)
		return
	_mat.set_shader_parameter("mode", mode)
	_amount = 0.0
	_mat.set_shader_parameter("amount", 0.0)
	_rect.visible = true
	set_process(true)
	if mode == Mode.THERMAL:
		_scan_t = 0.0
		_scan()


func shutdown() -> void:
	set_mode(Mode.OFF)
	_restore_all()


func _process(delta: float) -> void:
	_t += delta
	_amount = minf(1.0, _amount + delta * 4.0)   # quick fade-in (a short flicker like a real sensor warming up)
	if _mat != null:
		_mat.set_shader_parameter("time", _t)
		var flick := 1.0
		if _amount < 1.0:
			flick = _amount * (0.7 + 0.3 * sin(_t * 90.0))
		_mat.set_shader_parameter("amount", flick)
	if mode == Mode.THERMAL:
		_scan_t -= delta
		if _scan_t <= 0.0:
			_scan_t = SCAN_PERIOD
			_scan()


func _hot_material(heat: float) -> ShaderMaterial:
	var key := int(round(heat * 100.0))
	if _hot_mats.has(key):
		return _hot_mats[key]
	if _hot_shader == null:
		_hot_shader = Shader.new()
		_hot_shader.code = HOT_SHADER_CODE
	var m := ShaderMaterial.new()
	m.shader = _hot_shader
	m.set_shader_parameter("heat", clampf(heat, 0.4, 1.0))
	_hot_mats[key] = m
	return m


## Finds every heat source and paints its meshes with the marker material (new ones appear / old ones are freed all the time).
func _scan() -> void:
	var tree := get_tree()
	if tree == null:
		return
	# forget meshes that no longer exist
	for id in _applied.keys():
		if not is_instance_valid((_applied[id] as Dictionary)["mi"]):
			_applied.erase(id)
	for entry in HEAT_GROUPS:
		var heat: float = entry[1]
		for n in tree.get_nodes_in_group(String(entry[0])):
			if n is Node3D and (n as Node).is_inside_tree():
				var h := heat
				if String(entry[0]) == "heat_source" and (n as Node).has_meta("heat"):
					h = float((n as Node).get_meta("heat"))
				_paint(n as Node, h)


func _paint(root: Node, heat: float) -> void:
	if root is MeshInstance3D:
		_paint_mesh(root as MeshInstance3D, heat)
	for c in root.get_children():
		_paint(c, heat)


func _paint_mesh(mi: MeshInstance3D, heat: float) -> void:
	var id := mi.get_instance_id()
	var hm := _hot_material(heat)
	if _applied.has(id):
		var rec: Dictionary = _applied[id]
		if not is_equal_approx(float(rec["heat"]), heat):
			rec["heat"] = heat
			mi.material_override = hm
		elif mi.material_override != hm:
			mi.material_override = hm   # some other script changed it meanwhile: back to hot
		return
	_applied[id] = {"mi": mi, "prev": mi.material_override, "heat": heat}
	mi.material_override = hm


func _restore_all() -> void:
	for id in _applied.keys():
		var rec: Dictionary = _applied[id]
		var mv: Variant = rec["mi"]
		if is_instance_valid(mv):
			var mi := mv as MeshInstance3D
			var prev: Variant = rec["prev"]
			if prev == null or is_instance_valid(prev):
				mi.material_override = prev as Material
	_applied.clear()


func _exit_tree() -> void:
	_restore_all()
