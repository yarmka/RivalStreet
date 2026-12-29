class_name DeathFlash
extends Node3D
## A light white flash in the world where a player / citizen / cop / bot / driver dies. One short-lived node (a white omni light + a small
## additive glow), nothing is kept: it frees itself after LIFE seconds. At most MAX_AT_ONCE flashes live at the same time (a massacre or a
## chain explosion must not stack lights on the phone).

const LIFE := 0.22
const MAX_AT_ONCE := 3
static var _alive: int = 0
static var _mesh: QuadMesh = null
static var _mat: StandardMaterial3D = null

var _t := 0.0
var _light: OmniLight3D
var _glow: MeshInstance3D
var _m: StandardMaterial3D


## Call anywhere: DeathFlash.at(node_in_tree, world_position)
static func at(from: Node, pos: Vector3) -> void:
	if from == null or not from.is_inside_tree() or _alive >= MAX_AT_ONCE:
		return
	var root: Node = from.get_tree().current_scene
	if root == null:
		return
	var f := DeathFlash.new()
	root.add_child(f)
	f.global_position = pos + Vector3.UP * 1.0


func _ready() -> void:
	_alive += 1
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 1.0, 1.0)
	_light.light_energy = 2.6
	_light.omni_range = 6.0
	_light.shadow_enabled = false
	add_child(_light)
	if _mesh == null:
		_mesh = QuadMesh.new()
		_mesh.size = Vector2(1.3, 1.3)
		_mat = StandardMaterial3D.new()
		_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		_mat.albedo_color = Color(1, 1, 1, 0.55)
		_mat.albedo_texture = _glow_tex()
		_mat.no_depth_test = false
		_mesh.material = _mat
	_glow = MeshInstance3D.new()
	_glow.mesh = _mesh
	_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_m = _mat.duplicate() as StandardMaterial3D   # its own fade
	_glow.material_override = _m
	add_child(_glow)


static func _glow_tex() -> Texture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(1.0, 0.5)
	t.width = 64
	t.height = 64
	return t


func _process(delta: float) -> void:
	_t += delta
	var k: float = 1.0 - clampf(_t / LIFE, 0.0, 1.0)
	_light.light_energy = 2.6 * k * k
	_m.albedo_color.a = 0.55 * k
	_glow.scale = Vector3.ONE * (1.0 + (1.0 - k) * 1.2)
	if _t >= LIFE:
		queue_free()


func _exit_tree() -> void:
	_alive = maxi(_alive - 1, 0)
