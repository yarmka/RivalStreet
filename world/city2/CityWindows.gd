extends RefCounted
## Section 5: night windows for every model building, drawn as a next_pass over its own materials (world-position grid).
## level: 1 = homes, 1.4 = towers, 2 = shops / commercial (also a lit ground-floor shopfront).
## MultiMesh copies give their own base height / level in the instance custom data (r = base y, g = level, a = 1).

const CODE := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, shadows_disabled;
global uniform float city_night;
global uniform float win_glow;
uniform float base_y = 0.0;
uniform float level = 1.0;
uniform sampler2D base_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float has_tex = 0.0;
uniform vec3 uv_scale = vec3(1.0);
uniform vec3 uv_offset = vec3(0.0);
varying vec3 wpos;
varying vec3 wn;
varying vec2 info;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	info = INSTANCE_CUSTOM.a > 0.5 ? INSTANCE_CUSTOM.rg : vec2(base_y, level);
}
void fragment() {
	vec3 n = normalize(wn);
	float wall = step(abs(n.y), 0.35);
	vec2 t = normalize(vec2(-n.z, n.x) + vec2(1e-5, 0.0));
	float h = wpos.y - info.x;
	vec2 g = vec2(dot(wpos.xz, t) / 2.4, h / 3.2);
	vec2 c = floor(g);
	vec2 f = fract(g);
	float win = step(0.22, f.x) * step(f.x, 0.78) * step(0.3, f.y) * step(f.y, 0.8);
	vec2 bk = floor(wpos.xz / 16.0);
	float r = fract(sin(dot(c + bk * 7.0, vec2(12.9898, 78.233))) * 43758.5453);
	// more random AND far fewer lit windows: every building has its own "occupancy" (some are almost dark, a few are busy),
	// whole floors are dark now and then, and lit windows come in small irregular groups instead of an even sprinkle
	float bh = fract(sin(dot(bk, vec2(41.31, 17.77))) * 24634.6345);
	float occ = mix(0.04, 1.0, bh * bh);
	float fl = fract(sin(dot(vec2(c.y, bk.x + bk.y * 3.0), vec2(93.9898, 67.345))) * 51453.5453);
	float floor_on = step(0.30, fl);
	float r2 = fract(sin(dot(c * 1.7 + bk * 3.0, vec2(39.346, 11.135))) * 28947.2931);
	float base_share = info.y >= 2.0 ? 0.30 : (info.y > 1.2 ? 0.20 : 0.14);
	float share = base_share * occ * mix(0.5, 1.5, fl);
	float lit = win * step(1.0 - share, r) * step(0.25, r2) * floor_on * step(1.0, c.y);
	float front = step(2.0, info.y) * step(0.4, h) * step(h, 2.9) * step(0.06, f.x);
	float ground = (1.0 - step(2.0, info.y)) * win * step(c.y, 0.5) * step(1.0 - share, r) * step(0.25, r2);
	// the light comes from UNDER the building texture: the glow is multiplied by the texture itself, so frames, bars, curtains and
	// the glass pattern stay visible and the dark parts of the texture stay dark (it is no longer a flat bright square)
	vec3 tc = texture(base_tex, UV * uv_scale.xy + uv_offset.xy).rgb;
	float lum = dot(tc, vec3(0.299, 0.587, 0.114));
	float glass = mix(1.0, smoothstep(0.04, 0.45, lum) * 0.8 + 0.2, has_tex);
	vec3 tint = mix(vec3(1.0), normalize(tc + 0.15) * 1.6, has_tex * 0.5);
	vec3 warm = vec3(1.0, 0.76, 0.42) * tint;
	float soft = smoothstep(0.22, 0.3, f.x) * (1.0 - smoothstep(0.7, 0.78, f.x)) * smoothstep(0.3, 0.38, f.y) * (1.0 - smoothstep(0.72, 0.8, f.y));
	float lit_s = lit * mix(1.0, soft, 0.6);
	float bright = mix(0.6, 1.25, r2);   // every lit window has its own brightness
	ALBEDO = warm * wall * city_night * win_glow * glass * max(max(lit_s, ground) * (0.35 + 0.2 * info.y) * bright, front * 0.45 * step(0.5, bh));
}
"""

static var _shader: Shader = null


static func material(level: float, base_y: float) -> ShaderMaterial:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = CODE
	var m := ShaderMaterial.new()
	m.shader = _shader
	m.set_shader_parameter("level", level)
	m.set_shader_parameter("base_y", base_y)
	return m


## Gives this mesh copies of its materials with the window pass (the imported materials stay untouched).
static func dress(mesh: Mesh, pass_mat: ShaderMaterial) -> Mesh:
	var out: Mesh = mesh.duplicate() as Mesh
	for i in out.get_surface_count():
		var m := out.surface_get_material(i) as BaseMaterial3D
		if m == null or m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			continue
		var c := m.duplicate() as BaseMaterial3D
		var pm: ShaderMaterial = pass_mat.duplicate() as ShaderMaterial
		if c.albedo_texture != null:
			pm.set_shader_parameter("base_tex", c.albedo_texture)
			pm.set_shader_parameter("has_tex", 1.0)
			pm.set_shader_parameter("uv_scale", c.uv1_scale)
			pm.set_shader_parameter("uv_offset", c.uv1_offset)
		c.next_pass = pm
		out.surface_set_material(i, c)
	return out


## Every MeshInstance3D under `node` (single placed buildings: hospital, school, police ...).
static func apply(node: Node, level: float, base_y: float) -> void:
	var pm: ShaderMaterial = material(level, base_y)
	var list: Array = node.find_children("*", "MeshInstance3D", true, false)
	for n in list:
		var mi := n as MeshInstance3D
		if mi.mesh != null:
			mi.mesh = dress(mi.mesh, pm)
