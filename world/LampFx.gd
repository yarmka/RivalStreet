extends Node3D
## Street-lamp effects, almost free on the GPU (replaces most of the real SpotLight3D lights):
##  1) BAKED ground light: every lamp is drawn once (on a worker thread) into one small R8 texture. The road shaders read it through the
##     global shader parameters "lamp_light" + "lamp_rect" and add a warm emission. No real light, no per-light pixel cost.
##  2) BEAM: one MultiMesh of open cones (one per lamp), additive, soft edges (fresnel) + bright at the bulb and fading to the ground.
##  3) GLARE: one MultiMesh of camera-facing quads. A small glow always; when the camera looks right at a lamp a star (6 spikes) +
##     a horizontal streak + a faint ring grow around the bulb, like a real lens does.
## Everything is skipped in the vertex shader (degenerate / off-screen) when a lamp is far away or it is day, so no pixels are shaded.
## CityDressing creates this node (child, same local space as the lamp heads). LampBreak calls set_lamp_hidden() for a broken / restored lamp.

const GS = preload("res://ui/GameSettings.gd")

const SPREAD: float = 0.85           # the whole light spread is 15% smaller than before (pool 13 m -> 11.05 m, beam radius, spot range / angle)
const POOL_R: float = 13.0 * SPREAD  # radius of the baked light pool on the ground (m)
const TEXEL: float = 0.5             # metres per texel of the baked ground light
const BEAM_H: float = 7.6            # beam length (m): bulb height (about 8.1 m) down to the ground
const BEAM_R: float = 5.4 * SPREAD   # beam radius at the ground (m)
const BULB_DROP: float = 0.25        # the beam / glare start a bit under the lamp head
const WARM := Color(1.0, 0.72, 0.28)

static var _globals_added: bool = false

var _h: Array = []                  # original head positions (local), same order as CityDressing._heads
var _beam: MultiMeshInstance3D
var _flare: MultiMeshInstance3D
var _hidden: PackedByteArray

# baked ground light
var _acc: PackedFloat32Array         # summed light per texel (0..n)
var _gw: int = 0
var _gh: int = 0
var _x0: float = 0.0                 # world x / z of texel (0,0)
var _z0: float = 0.0
var _img: Image
var _tex: ImageTexture
var _task: int = -1
var _data := PackedByteArray()      # first ground-light picture, made on the worker thread
var texel: float = TEXEL             # coarser for a city that is kilometres wide
var _pending: Array = []             # [head0, n, hidden] toggles that came while the bake was still running


## Must run before any road shader that uses the globals is compiled (CityDressing._ready calls it first).
static func ensure_globals() -> void:
	if _globals_added or ProjectSettings.has_setting("shader_globals/lamp_light"):
		return
	_globals_added = true
	var black := Image.create(2, 2, false, Image.FORMAT_R8)
	RenderingServer.global_shader_parameter_add(&"lamp_light", RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, ImageTexture.create_from_image(black))
	RenderingServer.global_shader_parameter_add(&"lamp_rect", RenderingServer.GLOBAL_VAR_TYPE_VEC4, Vector4(0, 0, 0, 0))


func setup(heads: Array) -> void:
	ensure_globals()
	_h = heads.duplicate()
	_hidden.resize(_h.size())
	if _h.is_empty():
		return
	var preset: int = int(GS.get_value("preset"))
	_start_bake()
	if preset >= 1:   # "very low" keeps only the baked ground light
		_build_beam()
		_build_flare()


# ---------------------------------------------------------------- baked ground light
func _world(p: Vector3) -> Vector3:
	return to_global(p)


func _start_bake() -> void:
	var mn := Vector2(INF, INF)
	var mx := Vector2(-INF, -INF)
	for p in _h:
		var w: Vector3 = _world(p)
		mn = Vector2(minf(mn.x, w.x), minf(mn.y, w.z))
		mx = Vector2(maxf(mx.x, w.x), maxf(mx.y, w.z))
	mn -= Vector2.ONE * (POOL_R + 2.0)
	mx += Vector2.ONE * (POOL_R + 2.0)
	texel = maxf(TEXEL, maxf(mx.x - mn.x, mx.y - mn.y) / 2048.0)
	_x0 = mn.x
	_z0 = mn.y
	_gw = int(ceil((mx.x - mn.x) / texel))
	_gh = int(ceil((mx.y - mn.y) / texel))
	_acc.resize(_gw * _gh)
	_acc.fill(0.0)
	var heads_w: Array = []
	for p in _h:
		heads_w.append(_world(p))
	_task = WorkerThreadPool.add_task(_bake_job.bind(heads_w), false, "lamp_ground_bake")
	set_process(true)


func _bake_job(heads_w: Array) -> void:
	for w in heads_w:
		_stamp(w, 1.0)
	_data = _bytes()


## Adds (sign = 1) or removes (sign = -1) the light pool of one lamp. Same maths for both, so removing leaves no trace.
func _stamp(w: Vector3, sign_k: float) -> void:
	var cx: float = (w.x - _x0) / texel
	var cz: float = (w.z - _z0) / texel
	var rt: float = POOL_R / texel
	var ix0: int = maxi(int(floor(cx - rt)), 0)
	var ix1: int = mini(int(ceil(cx + rt)), _gw - 1)
	var iz0: int = maxi(int(floor(cz - rt)), 0)
	var iz1: int = mini(int(ceil(cz + rt)), _gh - 1)
	var inv: float = 1.0 / rt
	for z in range(iz0, iz1 + 1):
		var dz: float = (float(z) + 0.5 - cz) * inv
		var row: int = z * _gw
		for x in range(ix0, ix1 + 1):
			var dx: float = (float(x) + 0.5 - cx) * inv
			var d2: float = dx * dx + dz * dz
			if d2 >= 1.0:
				continue
			var a: float = 1.0 - sqrt(d2)
			_acc[row + x] += a * a * sign_k * 0.8


func _bytes() -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(_gw * _gh)
	for i in data.size():
		var a: float = _acc[i]
		if a > 0.0:
			data[i] = int(minf(a, 1.0) * 255.0)
	return data


func _upload(first: bool) -> void:
	var data := _data if first and not _data.is_empty() else _bytes()
	_data = PackedByteArray()
	if first or _img == null:
		_img = Image.create_from_data(_gw, _gh, false, Image.FORMAT_R8, data)
		_tex = ImageTexture.create_from_image(_img)
		RenderingServer.global_shader_parameter_set(&"lamp_light", _tex)
		RenderingServer.global_shader_parameter_set(&"lamp_rect", Vector4(_x0, _z0, 1.0 / (float(_gw) * texel), 1.0 / (float(_gh) * texel)))
	else:
		_img.set_data(_gw, _gh, false, Image.FORMAT_R8, data)
		_tex.update(_img)


# ---------------------------------------------------------------- beam + glare
func _build_beam() -> void:
	var cm := CylinderMesh.new()
	cm.top_radius = 0.12
	cm.bottom_radius = BEAM_R
	cm.height = BEAM_H
	cm.radial_segments = 16
	cm.rings = 1
	cm.cap_top = false
	cm.cap_bottom = false
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = BEAM_SHADER
	mat.shader = sh
	mat.set_shader_parameter("h_half", BEAM_H * 0.5)
	_beam = _make_mm(cm, mat, Vector3(0, -(BEAM_H * 0.5 + BULB_DROP), 0))


func _build_flare() -> void:
	var qm := QuadMesh.new()
	qm.size = Vector2.ONE
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = FLARE_SHADER
	mat.shader = sh
	_flare = _make_mm(qm, mat, Vector3(0, -BULB_DROP, 0))
	_flare.extra_cull_margin = 16.0


func _make_mm(mesh: Mesh, mat: Material, offset: Vector3) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = _h.size()
	for i in _h.size():
		mm.set_instance_transform(i, Transform3D(Basis(), (_h[i] as Vector3) + offset))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)
	return mmi


# ---------------------------------------------------------------- broken / restored lamps (LampBreak)
func set_lamp_hidden(head0: int, n: int, hidden: bool) -> void:
	if _task >= 0:
		_pending.append([head0, n, hidden])   # the bake is still running: apply when it is done
		return
	_apply_hidden(head0, n, hidden)
	_upload(false)


func _apply_hidden(head0: int, n: int, hidden: bool) -> void:
	for k in n:
		var i: int = head0 + k
		if i >= _h.size() or (_hidden[i] == 1) == hidden:
			continue
		_hidden[i] = 1 if hidden else 0
		_stamp(_world(_h[i]), -1.0 if hidden else 1.0)
		for mmi in [_beam, _flare]:
			if mmi == null:
				continue
			var off := Vector3(0, -(BEAM_H * 0.5 + BULB_DROP), 0) if mmi == _beam else Vector3(0, -BULB_DROP, 0)
			var b := Basis.from_scale(Vector3.ONE * 0.0001) if hidden else Basis()
			(mmi.multimesh as MultiMesh).set_instance_transform(i, Transform3D(b, (_h[i] as Vector3) + off))


func _process(_delta: float) -> void:
	if _task < 0:
		set_process(false)
		return
	if not WorkerThreadPool.is_task_completed(_task):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	for e in _pending:
		_apply_hidden(int(e[0]), int(e[1]), bool(e[2]))
	_pending.clear()
	_upload(true)
	set_process(false)


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


# ---------------------------------------------------------------- shaders
## Open cone: brightest near the bulb, fades to the ground, soft edge (fresnel) so it reads as light in dusty air, not as a solid cone.
const BEAM_SHADER := """
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never, cull_disabled, fog_disabled;
global uniform float city_night;
global uniform float fx_mist;
uniform vec3 tint = vec3(1.0, 0.70, 0.30);
uniform float strength = 0.085;
uniform float h_half = 3.8;
varying float v_h;
varying float v_fade;
void vertex(){
	vec3 c = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float d = length(c);
	vec3 vp = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_fade = (1.0 - smoothstep(60.0, 100.0, d)) * smoothstep(1.5, 6.0, length(vp)) * step(0.03, city_night);
	v_h = clamp(VERTEX.y / h_half * 0.5 + 0.5, 0.0, 1.0);
	if (v_fade <= 0.002) { VERTEX = vec3(0.0); }
}
void fragment(){
	float f = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float edge = pow(f, 2.6);
	float axial = pow(v_h, 1.9);
	float a = edge * axial * v_fade * city_night * strength * (1.25 + 1.6 * fx_mist);
	ALBEDO = tint;
	ALPHA = clamp(a, 0.0, 1.0);
}
"""

## Camera-facing quad on every bulb. v_star = how directly the camera looks at the bulb (0..1).
const FLARE_SHADER := """
shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never, cull_disabled, fog_disabled;
global uniform float city_night;
uniform vec3 tint = vec3(1.0, 0.72, 0.30);
varying float v_star;
varying float v_fade;
varying float v_pulse;
void vertex(){
	vec3 c = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float d = length(c);
	vec3 dir = c / max(d, 0.001);
	float focus = -dir.z;
	v_star = smoothstep(0.93, 0.999, focus) * (1.0 - smoothstep(35.0, 95.0, d));
	v_fade = (1.0 - smoothstep(260.0, 420.0, d)) * smoothstep(0.8, 2.5, d) * step(0.03, city_night) * step(0.05, -c.z);
	v_pulse = 0.95 + 0.05 * sin(TIME * 9.0 + c.x * 1.7);
	if (v_fade <= 0.002) {
		POSITION = vec4(2.0, 2.0, 2.0, 1.0);
	} else {
		float scale = mix(max(3.8, d * 0.022), clamp(d * 0.2, 4.2, 9.0), v_star);
		vec3 vp = c + vec3(VERTEX.xy * scale, 0.0) - dir * 0.5;
		POSITION = PROJECTION_MATRIX * vec4(vp, 1.0);
	}
}
void fragment(){
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	float ang = atan(p.y, p.x);
	float core = exp(-r * r * 140.0);
	float halo = exp(-r * 11.0);
	// veiling glare: the soft wide haze the eye adds around a bright lamp
	float veil = 1.0 / (1.0 + r * r * 45.0);
	// many thin uneven rays (like eyelashes / the eye lens), not a symmetric star
	float n = sin(ang * 23.0 + 1.3) * sin(ang * 37.0 + 4.1) + 0.6 * sin(ang * 11.0 + 2.2);
	float rays = pow(clamp(n * 0.65, 0.0, 1.0), 2.0) * exp(-r * 4.5) * smoothstep(0.02, 0.14, r);
	float a = core * 1.2 + halo * 0.35 + veil * mix(0.04, 0.14, v_star) + v_star * rays * 0.35;
	a *= 1.0 - smoothstep(0.55, 1.0, r);
	a *= v_fade * city_night * v_pulse;
	ALBEDO = mix(tint, vec3(1.0, 0.96, 0.88), clamp(core * 1.5, 0.0, 1.0));
	ALPHA = clamp(a, 0.0, 1.0);
}
"""
