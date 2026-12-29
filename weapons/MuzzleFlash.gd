extends Node3D
## One muzzle flash. Local -Z = barrel direction, +Y = up, +X = right.
##  - 3 crossed plume quads along the barrel (hidden head-on by their own facing fade)
##  - a head-on burst (uneven spikes) + a soft halo
##  - side jets through a muzzle brake: sniper = left + right, AKM slant brake = up-right
##  - an orange light
## The owner moves it, shows and hides it; fire() restarts the animation for a new shot.

const FireFx = preload("res://weapons/FireFx.gd")

## per weapon: plume length, plume width, burst size, side jets
const PROFILE := {
	"pistol": [0.6, 0.8, 0.85, []],
	"uzi": [0.65, 1.1, 1.15, []],
	"akm": [1.0, 1.0, 1.0, [Vector3(0.6, 0.8, 0.0)]],
	"shotgun": [1.15, 1.85, 1.25, []],
	"sniper": [0.85, 0.85, 0.9, [Vector3(1.0, 0.1, 0.0), Vector3(-1.0, 0.1, 0.0)]],
	"mg": [1.3, 1.2, 1.3, []],
}

var _plume: Node3D
var _jets: Node3D
var _burst: MeshInstance3D
var _halo: MeshInstance3D
var _halo_mat: StandardMaterial3D
var _light: OmniLight3D
var _plume_mat: ShaderMaterial
var _burst_mat: ShaderMaterial
var _t := 0.0
var _dur := 0.06
var _first := true
var _kind := ""


func build(halo_tex: Texture2D) -> void:
	name = "MuzzleFlash"
	_plume_mat = FireFx.material("plume", FireFx.PLUME)
	_burst_mat = FireFx.material("burst", FireFx.BURST)
	_plume = Node3D.new()
	add_child(_plume)
	for k in 3:
		var f := _quad(Vector2(0.52, 0.27), _plume_mat)
		f.transform = Transform3D(Basis(Vector3(0.0, 0.0, 1.0), PI / 3.0 * float(k)) * Basis(Vector3(0.0, 1.0, 0.0), PI * 0.5), Vector3(0.0, 0.0, -0.26))
		_plume.add_child(f)
	_jets = Node3D.new()
	add_child(_jets)
	_burst = _quad(Vector2.ONE * 0.24, _burst_mat)
	_burst.position = Vector3(0.0, 0.0, -0.04)
	add_child(_burst)
	_halo_mat = StandardMaterial3D.new()
	_halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_halo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_halo_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_halo_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	_halo_mat.billboard_keep_scale = true
	_halo_mat.disable_fog = true
	_halo_mat.albedo_texture = halo_tex
	_halo = _quad(Vector2.ONE * 0.42, _halo_mat)
	_halo.position = Vector3(0.0, 0.0, -0.07)
	add_child(_halo)
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.66, 0.32)
	_light.omni_range = 1.3
	_light.omni_attenuation = 2.2
	_light.shadow_enabled = false
	_light.position = Vector3(0.0, 0.0, -0.15)
	add_child(_light)


func _quad(size: Vector2, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = size
	mi.mesh = q
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _set_kind(kind: String) -> void:
	if kind == _kind:
		return
	_kind = kind
	for c in _jets.get_children():
		c.queue_free()
	var prof: Array = PROFILE.get(kind, PROFILE["akm"])
	for d: Vector3 in prof[3]:
		var dir := (d.normalized() + Vector3(0.0, 0.0, -0.35)).normalized()
		var fwd := Vector3(0.0, 0.0, -1.0)
		var side := (fwd - dir * fwd.dot(dir)).normalized()
		for k in 2:
			var y := side if k == 0 else dir.cross(side).normalized()
			var f := _quad(Vector2(0.24, 0.11), _plume_mat)
			f.transform = Transform3D(Basis(dir, y, dir.cross(y)), dir * 0.12)
			_jets.add_child(f)


## a new shot
func fire(kind: String, duration: float) -> void:
	_set_kind(kind)
	var prof: Array = PROFILE.get(kind, PROFILE["akm"])
	_dur = maxf(duration, 0.02)
	_t = 0.0
	_first = true
	# no two shots look alike; by day part of them are only a faint spit
	var strength := randf_range(0.7, 1.15)
	_plume.scale = Vector3(float(prof[1]) * strength, float(prof[1]) * strength, float(prof[0]) * randf_range(0.65, 1.2))
	_jets.scale = Vector3.ONE * randf_range(0.75, 1.2)
	_burst.scale = Vector3.ONE * float(prof[2]) * strength
	_halo.scale = Vector3.ONE * float(prof[2]) * strength
	var seed_v := randf()
	_plume_mat.set_shader_parameter("seed", seed_v)
	_burst_mat.set_shader_parameter("seed", seed_v)
	_set_age(0.0)
	_light.light_energy = 3.0 * FireFx.light_mul()


func _set_age(a: float) -> void:
	_plume_mat.set_shader_parameter("age", a)
	_burst_mat.set_shader_parameter("age", a)
	_halo_mat.albedo_color = Color(1.0, 0.55, 0.2, FireFx.glow_mul() * 0.55 * (1.0 - a))


func _process(delta: float) -> void:
	if not visible:
		return
	if _first:   # the first drawn frame is always the start of the flash, even at a low frame rate
		_first = false
		return
	_t += delta
	_set_age(clampf(_t / _dur, 0.0, 1.0))
