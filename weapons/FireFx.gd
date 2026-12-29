extends RefCounted
## Shared look of every fire in the game: muzzle flash, explosion fireball, burning cars, rocket motor, smoke lit by fire.
## Day / night: DayNightCycle calls set_night() (0 = noon, 1 = night). Shaders read the global uniform fx_night,
## lights and glows use light_mul() / glow_mul(). By day fire is pale and thin, at night it is bright and blooms.
## Colour = temperature (white-yellow -> orange -> deep red). Blend = premultiplied alpha: it can cover a bright sky by day
## (still visible) and adds light at night.
## Use through:  const FireFx = preload("res://weapons/FireFx.gd")

const DEFAULT_NIGHT := 0.35   # menus / maps without a day cycle

static var night := DEFAULT_NIGHT
static var _declared := false
static var _noise: ImageTexture
static var _shaders := {}
static var _mats := {}


static func set_night(k: float) -> void:
	k = clampf(k, 0.0, 1.0)
	_ensure_global()
	if absf(k - night) < 0.004:
		return
	night = k
	RenderingServer.global_shader_parameter_set(&"fx_night", night)


## lights cast by fire: hardly visible under the sun, strong in the dark
static func light_mul() -> float:
	return lerpf(0.2, 1.2, night)


## soft halos / glow sprites
static func glow_mul() -> float:
	return lerpf(0.3, 1.0, night)


## light used by the smoke (sun by day, moon by night). DayNightCycle calls it.
static func set_sun(dir: Vector3, col: Color) -> void:
	_ensure_global()
	RenderingServer.global_shader_parameter_set(&"fx_sun_dir", dir)
	RenderingServer.global_shader_parameter_set(&"fx_sun_col", Vector3(col.r, col.g, col.b))


static func _ensure_global() -> void:
	if _declared:
		return
	_declared = true
	if not ProjectSettings.has_setting("shader_globals/fx_sun_dir"):
		RenderingServer.global_shader_parameter_add(&"fx_sun_dir", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3(0.3, 0.8, 0.4).normalized())
		RenderingServer.global_shader_parameter_add(&"fx_sun_col", RenderingServer.GLOBAL_VAR_TYPE_VEC3, Vector3(0.9, 0.85, 0.75))
	if not ProjectSettings.has_setting("shader_globals/fx_night"):
		RenderingServer.global_shader_parameter_add(&"fx_night", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, night)


static func noise() -> ImageTexture:
	if _noise == null:
		var n := FastNoiseLite.new()
		n.seed = 1907
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.fractal_type = FastNoiseLite.FRACTAL_FBM
		n.fractal_octaves = 4
		n.frequency = 0.035
		var img := n.get_seamless_image(128, 128, false, false, 0.15, true)
		img.generate_mipmaps()
		_noise = SafeTex.from_image(img)
	return _noise


## one compiled Shader per source (the global uniform is declared before the source is compiled)
static func shader(key: String, code: String) -> Shader:
	if not _shaders.has(key):
		_ensure_global()
		var s := Shader.new()
		s.code = code
		_shaders[key] = s
	return _shaders[key]


static func material(key: String, code: String) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader(key, code)
	m.set_shader_parameter("noise_tex", noise())
	return m


## flames for CPUParticles3D quads. The particle colour ramp still drives temperature (green channel) and opacity (alpha).
## ball = rolling fireball (explosions), otherwise a licking tongue (burning car).
static func flame_material(ball: bool) -> ShaderMaterial:
	var key := "flame_ball" if ball else "flame_tongue"
	if not _mats.has(key):
		var m := material("flame", FLAME)
		m.set_shader_parameter("ball", 1.0 if ball else 0.0)
		_mats[key] = m
	return _mats[key]


## smoke for CPUParticles3D quads: ragged, dark at night, lit orange from below while it is young (under > 0)
static func smoke_material(under: float) -> ShaderMaterial:
	var key := "smoke_%0.2f" % under
	if not _mats.has(key):
		var m := material("smoke", SMOKE)
		m.set_shader_parameter("under", under)
		_mats[key] = m
	return _mats[key]


const COMMON := """
global uniform float fx_night;
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;

vec3 fire_ramp(float h) {
	vec3 c = mix(vec3(0.22, 0.015, 0.0), vec3(0.85, 0.14, 0.008), smoothstep(0.0, 0.35, h));
	c = mix(c, vec3(1.0, 0.45, 0.04), smoothstep(0.3, 0.62, h));
	c = mix(c, vec3(1.0, 0.75, 0.25), smoothstep(0.6, 0.85, h));
	return mix(c, vec3(1.0, 0.95, 0.75), smoothstep(0.84, 1.0, h));
}
"""

## camera-facing quad that keeps the node / particle scale, spun by `ang`
const BILLBOARD := """
mat4 billboard(mat4 view, mat4 inv_view, mat4 model, float ang) {
	mat4 w = mat4(normalize(inv_view[0]), normalize(inv_view[1]), normalize(inv_view[2]), model[3]);
	w = w * mat4(vec4(cos(ang), -sin(ang), 0.0, 0.0), vec4(sin(ang), cos(ang), 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	w = w * mat4(vec4(length(model[0].xyz), 0.0, 0.0, 0.0), vec4(0.0, length(model[1].xyz), 0.0, 0.0), vec4(0.0, 0.0, length(model[2].xyz), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	return view * w;
}
"""

const FLAME := "shader_type spatial;\nrender_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;\n" + COMMON + BILLBOARD + """
uniform float ball = 0.0;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
varying float v_seed;
varying float v_phase;

void vertex() {
	v_seed = fract(float(INSTANCE_ID) * 0.6180339);
	v_phase = clamp(INSTANCE_CUSTOM.y, 0.0, 1.0);
	MODELVIEW_MATRIX = billboard(VIEW_MATRIX, INV_VIEW_MATRIX, MODEL_MATRIX, INSTANCE_CUSTOM.x);
}

void fragment() {
	float n1 = texture(noise_tex, UV * vec2(0.55, 0.45) + vec2(v_seed, v_seed * 3.1 + TIME * 0.75)).r;
	float n2 = texture(noise_tex, UV * vec2(1.1, 0.9) + vec2(n1 * 0.25 - v_seed, TIME * 1.7 + v_seed * 7.0)).r;
	vec2 p = UV;
	p.x += (n1 - 0.5) * 0.45 * (1.0 - UV.y);
	float h = 1.0 - p.y;
	float hw = 0.44 * pow(max(sin(3.14159 * clamp(h * 0.82 + 0.14, 0.0, 1.0)), 0.0), 0.8) * (1.0 - 0.55 * h);
	float tongue = (1.0 - abs(p.x - 0.5) / max(hw, 0.001)) * smoothstep(0.0, 0.16, h);
	float orb = 1.0 - length(p - vec2(0.5)) * 2.0;
	float body = mix(tongue, orb, ball);
	float d = body * 1.25 + (n1 - 0.5) * 0.75 + (n2 - 0.5) * 0.25 - v_phase * 0.3;
	float edge = smoothstep(0.0, 0.1, min(min(UV.x, 1.0 - UV.x), min(UV.y, 1.0 - UV.y)));
	float a = smoothstep(0.0, 0.75, d) * edge * COLOR.a;
	// fade out where the flame meets the ground or a wall, instead of being cut by a straight line
	vec4 scene = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(depth_tex, SCREEN_UV).r, 1.0);
	a *= clamp((VERTEX.z - scene.z / scene.w) / mix(0.25, 2.0, ball), 0.0, 1.0);
	if (a < 0.004) {
		discard;
	}
	float heat = clamp(d * 0.55 + COLOR.g * 0.75 + (n2 - 0.5) * 0.5 - 0.12, 0.0, 1.0);
	ALBEDO = fire_ramp(heat) * a * mix(0.95, 1.9, fx_night);
	ALPHA = clamp(a * mix(0.75, 0.3, fx_night), 0.0, 1.0);
}
"""

const SMOKE := "shader_type spatial;\nrender_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;\n" + COMMON + BILLBOARD + """
// Volumetric-looking smoke on one quad per puff: a lumpy ball normal + a density sample toward the sun (self shadow),
// sky light from above, bright rim when the sun is behind, soft contact with the ground and walls.
global uniform vec3 fx_sun_dir;
global uniform vec3 fx_sun_col;
uniform float under = 0.0;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
varying float v_seed;
varying float v_phase;
varying vec3 v_l;

void vertex() {
	v_seed = fract(float(INSTANCE_ID) * 0.7548777);
	v_phase = clamp(INSTANCE_CUSTOM.y, 0.0, 1.0);
	float ang = INSTANCE_CUSTOM.x;
	vec3 s = (VIEW_MATRIX * vec4(fx_sun_dir, 0.0)).xyz;
	v_l = normalize(vec3(s.x * cos(ang) - s.y * sin(ang), -(s.x * sin(ang) + s.y * cos(ang)), s.z));
	MODELVIEW_MATRIX = billboard(VIEW_MATRIX, INV_VIEW_MATRIX, MODEL_MATRIX, ang);
}

float billow(vec2 uv, vec2 o1, vec2 o2) {
	float n1 = texture(noise_tex, uv * 0.75 + o1).r;
	float n2 = texture(noise_tex, uv * 1.9 + o2 + n1 * 0.3).r;
	return (n1 - 0.5) * 1.5 + (n2 - 0.5) * 0.9;
}

void fragment() {
	vec2 o1 = vec2(v_seed * 5.0, v_seed + TIME * 0.07);
	vec2 o2 = vec2(-v_seed, TIME * 0.16);
	vec2 p = (UV - vec2(0.5)) * 2.0;
	float body = 1.0 - length(p);
	float n = billow(UV, o1, o2);
	float d = body * 1.3 + n;
	float a = smoothstep(0.0, 0.8, d) * smoothstep(0.0, 0.25, body) * COLOR.a;
	if (a < 0.004) {
		discard;
	}
	// density a little way toward the light: thicker there = this pixel is in the puff's own shadow
	vec2 q = UV + v_l.xy * 0.11;
	float dl = (1.0 - length(q - vec2(0.5)) * 2.0) * 1.3 + billow(q, o1, o2);
	float shade = clamp((dl - d) * 1.1 + 0.3, 0.0, 1.0);
	vec3 nrm = normalize(vec3(p * 0.9 + (d - dl) * v_l.xy * 1.5, sqrt(max(1.0 - dot(p, p), 0.0)) + 0.25));
	vec3 lv = vec3(v_l.x, v_l.y, v_l.z);
	float diff = clamp(dot(nrm, lv) * 0.55 + 0.45, 0.0, 1.0);
	vec3 amb = mix(vec3(0.50, 0.56, 0.66), vec3(0.055, 0.065, 0.10), fx_night) * (1.0 - 0.28 * p.y);
	vec3 light = amb * 0.75 + fx_sun_col * diff * (1.0 - 0.75 * shade) * 0.95;
	float back = pow(clamp(-v_l.z, 0.0, 1.0), 3.0) * (1.0 - smoothstep(0.1, 0.9, d));
	light += fx_sun_col * back * 0.9;
	vec3 c = COLOR.rgb * light * (0.85 + 0.3 * clamp(n + 0.5, 0.0, 1.0));
	float young = pow(1.0 - v_phase, 4.0);
	c += vec3(0.9, 0.28, 0.03) * under * young * smoothstep(0.25, 0.95, UV.y) * (0.25 + 0.9 * fx_night);
	vec4 scene = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(depth_tex, SCREEN_UV).r, 1.0);
	a *= clamp((VERTEX.z - scene.z / scene.w) / 0.7, 0.0, 1.0) * smoothstep(0.3, 1.8, -VERTEX.z);
	ALBEDO = c;
	ALPHA = clamp(a, 0.0, 1.0);
}
"""

## the plume of a muzzle flash on a flat quad: UV.x = 0 at the muzzle. Hot core first, then a torn fireball that moves out and breaks up.
const PLUME := "shader_type spatial;\nrender_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;\n" + COMMON + """
uniform float age = 0.0;
uniform float seed = 0.0;

void fragment() {
	float u = UV.x;
	float v = UV.y * 2.0 - 1.0;
	float n1 = texture(noise_tex, vec2(u * 0.55 - age * 0.3 + seed, v * 0.25 + seed * 2.3)).r;
	float n2 = texture(noise_tex, vec2(u * 1.2 - age * 0.5 + seed * 5.0, v * 0.6 + n1 * 0.3)).r;
	float hw = 0.14 + 0.86 * pow(max(sin(3.14159 * pow(u, 0.6)), 0.0), 0.9);
	float front = mix(0.55, 1.1, sqrt(age));
	float d = 1.0 - abs(v + (n1 - 0.5) * 0.6 * u) / hw + (n1 - 0.5) * 0.8 + (n2 - 0.5) * 0.25;
	d -= smoothstep(front - 0.4, front, u) * 1.6 + age * age * (1.3 - u * 0.6);
	float primary = exp(-u * u * 55.0 - v * v * 9.0) * (1.0 - age);
	float facing = smoothstep(0.04, 0.45, abs(dot(normalize(NORMAL), normalize(VIEW))));
	float edge = smoothstep(0.0, 0.12, 1.0 - abs(v)) * smoothstep(1.0, 0.85, u);
	float a = clamp(smoothstep(0.0, 0.85, d) * (1.0 - u * 0.45) + primary, 0.0, 1.0) * facing * edge;
	if (a < 0.004) {
		discard;
	}
	float heat = clamp(d * 0.45 + (1.0 - u) * 0.5 - age * 0.45 + primary, 0.0, 1.0);
	ALBEDO = fire_ramp(heat) * a * mix(0.7, 2.0, fx_night);
	ALPHA = a * mix(0.3, 0.12, fx_night);
}
"""

## the flash seen head-on: hot centre + uneven gas spikes (different every shot), camera-facing
const BURST := "shader_type spatial;\nrender_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;\n" + COMMON + BILLBOARD + """
uniform float age = 0.0;
uniform float seed = 0.0;

void vertex() {
	MODELVIEW_MATRIX = billboard(VIEW_MATRIX, INV_VIEW_MATRIX, MODEL_MATRIX, seed * 6.2831);
}

void fragment() {
	vec2 p = UV * 2.0 - vec2(1.0);
	float r = length(p);
	vec2 dir = p / max(r, 0.001);
	float ray = texture(noise_tex, dir * 0.55 + vec2(seed * 3.7, seed)).r;
	float n = texture(noise_tex, p * 0.7 + vec2(seed, -age * 0.3)).r;
	float spikes = clamp(1.0 - r / clamp((ray - 0.35) * 2.6, 0.06, 0.95), 0.0, 1.0);
	float core = exp(-r * r * 14.0);
	float a = clamp(core + spikes * spikes * 1.3 + (n - 0.55) * 0.35 * (1.0 - r), 0.0, 1.0) * clamp((1.0 - r) * 3.0, 0.0, 1.0) * (1.0 - age * 0.85);
	if (a < 0.004) {
		discard;
	}
	float heat = clamp(core * 1.1 + spikes * 0.55 + 0.25 - age * 0.4, 0.0, 1.0);
	ALBEDO = fire_ramp(heat) * a * mix(0.65, 1.9, fx_night);
	ALPHA = a * mix(0.25, 0.1, fx_night);
}
"""
