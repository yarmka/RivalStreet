extends Node
## Sniper scope: dark screen with a round lens (crosshair inside), optional night vision, and a small round red laser dot where the aim hits.
## WeaponController calls tick() every frame. Layer 9 = under the touch controls (10) and the weapon buttons (11).

const SHADER := """
shader_type canvas_item;
uniform sampler2D scr : hint_screen_texture, filter_linear;
uniform float open = 0.0;
uniform float nv = 0.0;
uniform float t = 0.0;
uniform vec2 res = vec2(1600.0, 720.0);
float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
void fragment() {
	vec2 p = (UV - 0.5) * vec2(res.x / res.y, 1.0);
	float r = 0.46;
	float d = length(p);
	vec3 c = texture(scr, SCREEN_UV).rgb;
	if (nv > 0.5) {
		float l = clamp(dot(c, vec3(0.3, 0.59, 0.11)) * 3.2 + 0.07, 0.0, 1.0);
		l += (hash(UV * res + t) - 0.5) * 0.14;
		l *= 0.93 + 0.07 * sin(UV.y * res.y * 1.4 + t * 30.0);
		c = vec3(0.12, 1.0, 0.30) * clamp(l, 0.0, 1.0);
	}
	c *= 1.0 - smoothstep(r * 0.72, r, d) * 0.55;
	float wv = abs(p.y) > 0.11 ? 0.0034 : 0.0009;
	float wh = abs(p.x) > 0.11 ? 0.0034 : 0.0009;
	float line = 0.0;
	if (abs(p.x) < wv && abs(p.y) < r && abs(p.y) > 0.008) line = 1.0;
	if (abs(p.y) < wh && abs(p.x) < r && abs(p.x) > 0.008) line = 1.0;
	c = mix(c, nv > 0.5 ? vec3(0.0, 0.25, 0.05) : vec3(0.0), line * 0.92);
	c = mix(c, vec3(0.0), smoothstep(r - 0.003, r + 0.003, d));
	COLOR = vec4(c, open);
}
"""

## Day scope. It only darkens and draws black, so it is black with an alpha: identical pixels, the screen is never read.
const PLAIN_SHADER := """
shader_type canvas_item;
render_mode blend_mix, unshaded;
uniform float open = 0.0;
uniform vec2 res = vec2(1600.0, 720.0);
void fragment() {
	vec2 p = (UV - 0.5) * vec2(res.x / res.y, 1.0);
	float r = 0.46;
	float d = length(p);
	float keep = 1.0 - smoothstep(r * 0.72, r, d) * 0.55;
	float wv = abs(p.y) > 0.11 ? 0.0034 : 0.0009;
	float wh = abs(p.x) > 0.11 ? 0.0034 : 0.0009;
	float line = 0.0;
	if (abs(p.x) < wv && abs(p.y) < r && abs(p.y) > 0.008) line = 1.0;
	if (abs(p.y) < wh && abs(p.x) < r && abs(p.x) > 0.008) line = 1.0;
	keep *= 1.0 - line * 0.92;
	keep *= 1.0 - smoothstep(r - 0.003, r + 0.003, d);
	COLOR = vec4(0.0, 0.0, 0.0, (1.0 - keep) * open);
}
"""

var _plain_mat: ShaderMaterial
var _rect: ColorRect
var _mat: ShaderMaterial
var _dot: MeshInstance3D
var _t := 0.0


func _ready() -> void:
	var cl := CanvasLayer.new()
	cl.layer = 9
	add_child(cl)
	_rect = ColorRect.new()
	_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sh := Shader.new()
	sh.code = SHADER
	_mat = ShaderMaterial.new()
	_mat.shader = sh
	var plain := Shader.new()
	plain.code = PLAIN_SHADER
	_plain_mat = ShaderMaterial.new()
	_plain_mat.shader = plain
	_rect.material = _plain_mat
	_rect.visible = false
	cl.add_child(_rect)
	_dot = make_dot()
	_dot.visible = false
	add_child(_dot)


## The laser dot: a FLAT glowing spot lying on the surface (not a billboard, so it is never a ball: at an angle it stretches into an ellipse like a real laser).
## Solid disc, hot centre, thin sharp edge. Also used for the other players' lasers (LanNet).
static func make_dot() -> MeshInstance3D:
	var g := Gradient.new()
	g.colors = PackedColorArray([Color(1.0, 0.75, 0.70, 1.0), Color(1.0, 0.12, 0.08, 1.0), Color(1.0, 0.05, 0.03, 1.0), Color(1.0, 0.05, 0.03, 0.0)])
	g.offsets = PackedFloat32Array([0.0, 0.30, 0.90, 1.0])
	var gt := GradientTexture2D.new()
	gt.gradient = g
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(1.0, 0.5)
	gt.width = 128
	gt.height = 128
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_MIX   # normal blend: stays clearly red even on bright surfaces (additive washed out there)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = gt
	m.emission_enabled = true
	m.emission = Color(1.0, 0.1, 0.05)
	m.emission_texture = gt
	m.emission_energy_multiplier = 6.0
	m.disable_receive_shadows = true
	m.no_depth_test = true
	m.render_priority = 50
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	var d := MeshInstance3D.new()
	d.mesh = q
	d.material_override = m
	d.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return d


## Diameter in metres: 1 cm up close, at most 4 cm far away.
static func dot_size(dist: float) -> float:
	return clampf(dist * 0.0004, 0.01, 0.04)


## Lays the dot flat on the surface (normal n) at pos, like a real laser: the spot is stretched along the surface by 1/cos(angle of incidence),
## so from the shooter's eye it still reads as a small round dot even on the ground far away (a plain flat disc turned into an invisible sliver there).
static func place_dot(d: MeshInstance3D, pos: Vector3, n: Vector3, cam_pos: Vector3, size: float) -> void:
	var v := cam_pos - pos
	if v.length() < 0.001:
		v = Vector3.UP
	v = v.normalized()
	if n.length() < 0.001:
		n = v
	n = n.normalized()
	if n.dot(v) < 0.0:
		n = -n
	var c := clampf(n.dot(v), 0.03, 1.0)
	var t := v - n * n.dot(v)   # in-surface direction towards the viewer
	if t.length() < 0.0001:
		t = Vector3.UP if absf(n.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
		t = (t - n * n.dot(t))
	t = t.normalized()
	var b := t.cross(n)
	d.global_transform = Transform3D(Basis(b * size, t * (size / c), n * size), pos + n * 0.002)


## (the normal scope uses PLAIN_SHADER: same picture by alpha blending, no screen copy)
## e: scope blend 0..1, nv: night vision on, hit: {position, normal, dist} or empty (aim is not on anything), res: screen size.
func tick(delta: float, e: float, nv: bool, hit: Dictionary, res: Vector2) -> void:
	_t += delta
	_rect.visible = e > 0.001
	if _rect.visible:
		var m: ShaderMaterial = _mat if nv else _plain_mat
		if _rect.material != m:
			_rect.material = m
		m.set_shader_parameter("open", clampf(e * 1.4, 0.0, 1.0))
		m.set_shader_parameter("res", res)
		if nv:
			m.set_shader_parameter("nv", 1.0)
			m.set_shader_parameter("t", fmod(_t, 50.0))
	var on := e > 0.6 and not hit.is_empty()
	_dot.visible = on
	if on:
		var dist: float = float(hit["dist"])
		var cam := get_viewport().get_camera_3d()
		place_dot(_dot, hit["position"] as Vector3, hit["normal"] as Vector3, cam.global_position if cam != null else Vector3.ZERO, dot_size(dist))
