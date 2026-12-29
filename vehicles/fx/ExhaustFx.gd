extends Node3D
class_name ExhaustFx
## Exhaust sparks + backfire (pop / crackle) for a car.  Child of Car.gd (the car's -Z is the rear).
##   Section 1: real-looking sparks (thin hot streaks that fly out and fall) + a real backfire flame (a ragged orange tongue of fire that shoots out of every tailpipe,
##              with a hot bright core) + a short light flash in the same colour.
##   Section 2: the backfire sound (exh_pop0..3.wav, cut from the three-wheeler recording) with random clip / pitch / volume.
## API:  setup(tips)  pop(strength 0..1)  update(delta, gas 0..1, rpm, running)  gain (0..1 distance attenuation)
## Triggers: lifting off the gas at revs -> a pop + a crackle of smaller pops;  on the rev limiter -> pops;  gear shift -> pop.  Each trigger only fires with POP_CHANCE (45%).
## The muffler only starts to glow red from the POPS_TO_GLOW-th (5th) pop.

const FireFx = preload("res://weapons/FireFx.gd")
const SND_PATH := "res://audio/car/exh_pop%d.wav"
const SND_COUNT := 4          # exh_pop0/1 = big bangs, exh_pop2/3 = small crackles
const LIFT_MIN_RPM := 1300.0   # low on purpose: a quick tap (gas, lift, gas) must spark every single time
const LIFT_COOLDOWN := 0.09
const POP_CHANCE := 0.45       # only 45% of gas lifts / gear shifts / limiter hits backfire (sound + flame + sparks); the rest do nothing
const POPS_TO_GLOW := 20        # the muffler starts to turn red only from the 5th pop (counted within POP_WINDOW seconds)
const START_HEAT := 0.15        # heat at the 5th pop = a dull red that you can just see
const POP_WINDOW := 3.0        # no pop for this long -> the pop counter starts again from 0
const LIMITER_RPM := 6900.0
const MAX_SPARKS := 26
## Backfire flame: orange only. FLAME_SCALE = size of the flame and its glow.
const FLAME_SCALE := 0.4
## The flame is one tongue (a thin cone that shoots out, bulges, then breaks up into a ragged tip) drawn by this shader; uniforms are set per pop.
const FLAME_SHADER := """shader_type spatial;
render_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;
global uniform float fx_night;

uniform vec4 col_core : source_color = vec4(0.8, 0.92, 1.0, 1.0);
uniform vec4 col_mid : source_color = vec4(0.25, 0.5, 1.0, 1.0);
uniform vec4 col_tip : source_color = vec4(0.08, 0.15, 0.75, 1.0);
uniform float age = 0.0;
uniform float flame_len = 0.7;
uniform float flame_width = 0.1;
uniform float flame_seed = 0.0;

varying float v_t;
varying vec2 v_dir;

float h21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnz(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = h21(i);
	float b = h21(i + vec2(1.0, 0.0));
	float c = h21(i + vec2(0.0, 1.0));
	float d = h21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// radius along the tongue: pipe-sized at the mouth, bulges out, closes to a point at the tip
float prof(float t) {
	float s = sin(3.14159 * pow(clamp(t, 0.0, 1.0), 0.55));
	return (0.28 + 0.72 * pow(max(s, 0.0), 0.8)) * (1.0 - smoothstep(0.82, 1.0, t));
}

void vertex() {
	float t = VERTEX.y + 0.5;
	vec2 dir = VERTEX.xz;
	float reach = clamp(age * 4.0, 0.0, 1.0);
	float grow = 1.0 - pow(1.0 - reach, 3.0);
	float len = flame_len * grow + 0.001;
	float n = vnz(vec2(dir.x * 2.0 + flame_seed + t * 5.0 - age * 16.0, dir.y * 2.0 + flame_seed * 1.7 + t * 3.0));
	float m = vnz(vec2(t * 3.5 - age * 11.0 + flame_seed * 2.3, dir.x * 1.3 - dir.y * 0.9 + flame_seed));
	float k = smoothstep(0.04, 0.45, t);
	float r = prof(t) * (1.0 - 0.3 * age) * mix(1.0, 0.25 + 1.1 * n + 1.0 * m, k);   // lumps and necks, different every pop
	vec2 sway = vec2(sin(t * 8.0 + flame_seed + age * 28.0), cos(t * 6.0 + flame_seed * 1.3 + age * 22.0)) * 0.3 * flame_width * t * t;
	sway += (vec2(vnz(vec2(t * 2.8 - age * 9.0, flame_seed)), vnz(vec2(flame_seed * 1.9, t * 2.8 - age * 9.0))) - 0.5) * 2.6 * flame_width * t;   // the whole tongue bends
	len *= 0.75 + 0.5 * vnz(vec2(dir.x * 1.7 + flame_seed, dir.y * 1.7 + age * 7.0));   // ragged end
	float e = 0.02;
	float slope = (prof(t + e) - prof(t - e)) / (2.0 * e) * flame_width / len;
	NORMAL = normalize(vec3(dir.x, -slope, dir.y));
	VERTEX = vec3(dir.x * r * flame_width + sway.x, t * len, dir.y * r * flame_width + sway.y);
	v_t = t;
	v_dir = dir;
}

void fragment() {
	float t = v_t;
	float rim = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float body = 0.25 + 0.75 * pow(rim, 0.8);
	float n = vnz(vec2(v_dir.x * 2.5 + flame_seed * 3.1 + t * 6.0 - age * 18.0, v_dir.y * 2.5 + t * 4.0 + flame_seed));
	float n2 = vnz(vec2(t * 9.0 - age * 26.0 + flame_seed, v_dir.x * 4.0 + v_dir.y * 3.0));
	float flick = 0.7 + 0.6 * n2;
	float shape = body * (1.0 - smoothstep(0.5, 1.0, t + (n - 0.5) * 0.6));
	float heat = clamp(body * 1.1 - t * 0.9 + (n2 - 0.5) * 0.25, 0.0, 1.0);
	vec3 c = mix(col_tip.rgb, col_mid.rgb, smoothstep(0.0, 0.5, heat));
	c = mix(c, col_core.rgb, smoothstep(0.55, 1.0, heat));
	// the gas tears into pockets; at night the very root burns blue (too faint to see by day)
	float tear = vnz(vec2(v_dir.x * 5.0 + t * 7.0 - age * 22.0, v_dir.y * 5.0 + flame_seed));
	shape *= mix(1.0, 0.55 + 0.9 * tear, smoothstep(0.2, 0.8, t));   // brighter and darker patches, no holes
	c = mix(c, vec3(0.16, 0.28, 1.0), (1.0 - smoothstep(0.04, 0.3, t)) * fx_night * 0.75);
	float life = smoothstep(0.0, 0.05, age) * (1.0 - smoothstep(0.3, 1.0, age));
	float a = clamp(shape * flick * life, 0.0, 1.0);
	ALBEDO = c * a * mix(0.75, 2.0, fx_night);
	ALPHA = a * mix(0.35, 0.15, fx_night);
}
"""
## Section 6: the muffler mesh heats up with every pop (heat 0..1) and glows orange (emission); it cools when the popping calms down.
const HEAT_PER_POP := 0.035    # + HEAT_PER_POP_S * strength per pop
const HEAT_PER_POP_S := 0.045
const HEAT_COOL := 0.18        # heat lost per second (full glow -> cold in about 6 s)
const HEAT_COOL_HOT := 0.12    # extra cooling per second at full heat (hot metal sheds heat faster)
const GLOW_COLOR := Color(1.0, 0.07, 0.015)   # deep red
const GLOW_MAX := 3.2          # emission energy at full heat

static var _spark_mat: StandardMaterial3D
static var _jet_mesh: CylinderMesh
static var _jet_shader: Shader
static var _tex: GradientTexture2D

var gain := 1.0
var pop_chance := POP_CHANCE   # per car: how often a lift-off / gear change / limiter hit backfires
var _tips: Array[Vector3] = []
var _spark: Array = []        # per tip: [CPUParticles3D, CPUParticles3D] (alternate so two quick pops overlap)
var _flame: Array = []        # per tip: the flame tongue (MeshInstance3D + ShaderMaterial)
var _bloom: Array = []        # per tip: a soft glow at the pipe mouth (camera-facing quad), so the flame also shows when you look straight into the pipe
var _fl_tw: Array = []        # per tip: the running flame Tween
var _light: Array = []        # per tip: SpotLight3D (a narrow cone along the flame, tilted up: it must not paint a round pool on the road)
var _flip: Array[int] = []
var _clips: Array[AudioStream] = []
var _snd: Array[AudioStreamPlayer3D] = []
var _snd_i := 0
var _gas_prev := 0.0
var _cd := 0.0
var _lim_t := 0.0
var _queue: Array = []        # pending crackle pops: [delay, strength]
var _armed := false           # gas was pressed -> the next release is a lift-off pop
var heat := 0.0               # 0..1 muffler temperature
var _pops := 0                # pops counted toward the glow (resets after POP_WINDOW seconds without a pop)
var _pop_idle := 0.0
var _glow_mats: Array = []    # StandardMaterial3D copies owned by this node (never shared with other meshes)
var _glow_last := -1.0


static func _make_tex() -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(0.5, 0.0)
	t.width = 32
	t.height = 32
	return t


static func _make_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA   # without it the texture alpha is ignored and a solid square shows
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = _tex
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.disable_receive_shadows = true
	return m


func _ready() -> void:
	for i in SND_COUNT:
		var path := SND_PATH % i
		if ResourceLoader.exists(path):
			_clips.append(ResourceTrace.load_res(path) as AudioStream)
		else:
			push_warning("ExhaustFx: missing " + path)
	for i in 3:   # a few players so quick pops do not cut each other off
		var p := AudioStreamPlayer3D.new()
		p.unit_size = 10.0
		p.max_distance = 90.0
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.bus = &"Master"
		add_child(p)
		_snd.append(p)


## tips = tailpipe mouths in car space (the car's metres)
func setup(tips: Array[Vector3]) -> void:
	_tips = tips
	if _tex == null:
		_tex = _make_tex()
		_spark_mat = _make_mat()
		_spark_mat.billboard_mode = BaseMaterial3D.BILLBOARD_DISABLED   # align_y: the streak lies along its flight
		_spark_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_make_jet_assets()
	for t in tips:
		var pair: Array = []
		for k in 2:
			var sp := _make_sparks()
			sp.position = t
			add_child(sp)
			pair.append(sp)
		_spark.append(pair)
		_flip.append(0)
		var jet := _make_jet()
		jet.position = t
		add_child(jet)
		_flame.append(jet)
		var bl := _make_bloom()
		bl.position = t + Vector3(0.0, 0.0, -0.1 * FLAME_SCALE)
		add_child(bl)
		_bloom.append(bl)
		_fl_tw.append(null)
		var l := SpotLight3D.new()
		l.light_color = Color(1.0, 0.55, 0.2)
		l.light_energy = 0.0
		l.spot_range = 2.6
		l.spot_angle = 11.0          # narrow: the flame lights the air behind the pipe, not the asphalt under it
		l.spot_attenuation = 1.2
		l.shadow_enabled = false
		l.visible = false             # PERF: a light with energy 0 still costs per-pixel work on every mesh in its cone; it is shown only while a flame burns
		l.position = t + Vector3(0.0, 0.0, -0.12)
		l.rotation_degrees = Vector3(6.0, 0.0, 0.0)   # a spot looks along its -Z = backwards (the car front is +Z); +6 deg tilts it up so even its lower edge stays above the ground
		add_child(l)
		_light.append(l)
	for s in _snd:
		var c := Vector3.ZERO
		for t in tips:
			c += t
		s.position = c / maxf(float(tips.size()), 1.0)


func _make_sparks() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = MAX_SPARKS
	p.lifetime = 0.55
	p.lifetime_randomness = 0.4
	p.explosiveness = 0.95
	p.randomness = 0.7
	p.local_coords = false                    # the sparks stay in the world while the car drives on
	p.direction = Vector3(0.0, 0.12, -1.0)    # out of the pipe, backwards
	p.spread = 22.0
	p.initial_velocity_min = 3.0
	p.initial_velocity_max = 9.0
	p.gravity = Vector3(0.0, -9.8, 0.0)
	p.damping_min = 0.6
	p.damping_max = 2.0
	p.particle_flag_align_y = true            # a streak along its direction of travel
	var ramp := Gradient.new()
	ramp.set_color(0, Color(1.0, 0.95, 0.75, 1.0))
	ramp.add_point(0.35, Color(1.0, 0.6, 0.18, 0.9))
	ramp.set_color(ramp.get_point_count() - 1, Color(0.8, 0.15, 0.0, 0.0))
	p.color_ramp = ramp
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 1.0))
	curve.add_point(Vector2(1.0, 0.25))
	p.scale_amount_curve = curve
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.2
	var q := QuadMesh.new()
	q.size = Vector2(0.01, 0.13)
	q.material = _spark_mat
	p.mesh = q
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return p


static func _make_jet_assets() -> void:
	var m := CylinderMesh.new()   # unit cylinder; the shader shapes it into the flame tongue
	m.top_radius = 1.0
	m.bottom_radius = 1.0
	m.height = 1.0
	m.radial_segments = 14
	m.rings = 14
	m.cap_top = false
	m.cap_bottom = false
	_jet_mesh = m
	_jet_shader = FireFx.shader("exhaust", FLAME_SHADER)


func _make_jet() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _jet_mesh
	var mat := ShaderMaterial.new()
	mat.shader = _jet_shader
	mi.material_override = mat
	mi.rotation_degrees = Vector3(-90.0, 0.0, 0.0)   # the cylinder's +Y (pipe -> tip) points out of the pipe, backwards (-Z)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 4.0                        # the shader stretches the mesh far outside its box
	mi.visible = false
	return mi


func _make_bloom() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(1.0, 1.0)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA   # fixes the blue / red square at the pipe
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_texture = _tex
	m.albedo_color = Color(1.0, 1.0, 1.0, 0.0)
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.disable_receive_shadows = true
	q.material = m
	mi.mesh = q
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visible = false
	return mi


## [core, mid, tip, glow]: orange, with a tiny random shift so no two flames are identical
func _flame_palette() -> Array:
	var j := randf_range(-0.04, 0.04)
	return [Color(1.0, 0.82 + j, 0.45), Color(1.0, 0.45 + j, 0.04), Color(0.8, 0.2 + j, 0.0), Color(1.0, 0.45, 0.06)]


func _flame_step(a: float, jet: MeshInstance3D, mat: ShaderMaterial, bl: MeshInstance3D, bm: StandardMaterial3D, bsize: float) -> void:
	mat.set_shader_parameter("age", a)
	bl.scale = Vector3.ONE * bsize * 0.45 * lerpf(0.7, 1.3, a)   # small: a big round halo looked fake
	var k := 1.0 - a
	bm.albedo_color = Color(bm.albedo_color.r, bm.albedo_color.g, bm.albedo_color.b, k * k * 0.4 * FireFx.glow_mul())


func _flame_off(jet: MeshInstance3D, bl: MeshInstance3D) -> void:
	jet.visible = false
	bl.visible = false


## one backfire: sparks + flame + light flash at every tailpipe, and the sound
func pop(strength: float = 1.0) -> void:
	if _tips.is_empty() or not is_inside_tree():
		return
	var s := clampf(strength, 0.15, 1.0)
	_pops += 1
	_pop_idle = 0.0
	if _pops == POPS_TO_GLOW:   # the first 4 pops stay cold; the 5th one makes the muffler start to turn red
		heat = maxf(heat, START_HEAT)
	elif _pops > POPS_TO_GLOW:   # every pop after that heats it more
		heat = minf(heat + HEAT_PER_POP + HEAT_PER_POP_S * s, 1.0)
	var pal := _flame_palette()
	var fdur := lerpf(0.11, 0.2, s) * randf_range(0.9, 1.15)
	var flen := lerpf(0.4, 1.15, s) * randf_range(0.8, 1.2) * FLAME_SCALE * lerpf(0.8, 1.25, FireFx.night)   # longer in the dark
	var fwid := lerpf(0.07, 0.15, s) * randf_range(0.85, 1.15) * FLAME_SCALE
	for i in _tips.size():
		var k: int = _flip[i]
		_flip[i] = 1 - k
		var sp := (_spark[i] as Array)[k] as CPUParticles3D
		var sv := s * randf_range(0.75, 1.0)
		sp.amount = int(lerpf(3.0, 9.0, sv))
		sp.initial_velocity_min = 2.0 + 2.5 * sv
		sp.initial_velocity_max = 5.0 + 7.0 * sv
		sp.spread = lerpf(16.0, 28.0, sv)
		sp.restart()
		sp.emitting = true
		var jet := _flame[i] as MeshInstance3D
		var bl := _bloom[i] as MeshInstance3D
		var mat := jet.material_override as ShaderMaterial
		mat.set_shader_parameter("col_core", pal[0])
		mat.set_shader_parameter("col_mid", pal[1])
		mat.set_shader_parameter("col_tip", pal[2])
		mat.set_shader_parameter("flame_len", flen)
		mat.set_shader_parameter("flame_width", fwid)
		mat.set_shader_parameter("flame_seed", randf() * 50.0)
		mat.set_shader_parameter("age", 0.0)
		jet.rotation_degrees = Vector3(-90.0 + randf_range(-4.0, 4.0), 0.0, randf_range(-5.0, 5.0))
		var bm := (bl.mesh as QuadMesh).material as StandardMaterial3D
		var gc: Color = pal[3]
		bm.albedo_color = Color(gc.r, gc.g, gc.b, 0.0)
		jet.visible = true
		bl.visible = true
		var old = _fl_tw[i]
		if old != null and (old as Tween).is_valid():
			(old as Tween).kill()
		var ftw := create_tween()
		_fl_tw[i] = ftw
		ftw.tween_method(_flame_step.bind(jet, mat, bl, bm, lerpf(0.4, 0.85, s) * FLAME_SCALE), 0.0, 1.0, fdur)
		ftw.tween_callback(_flame_off.bind(jet, bl))
		var l := _light[i] as SpotLight3D
		l.light_color = Color(gc.r, gc.g, gc.b)
		l.light_energy = 2.2 * s * FireFx.light_mul()
		l.visible = true
		var tw := l.create_tween()
		tw.tween_property(l, "light_energy", 0.0, 0.14)
		tw.tween_callback(l.set.bind("visible", false))
	_play(s)


func _play(s: float) -> void:
	if _clips.is_empty():
		return
	var big := _clips.size() >= 2 and s > 0.55
	var idx := randi() % mini(2, _clips.size()) if big else (2 + randi() % maxi(_clips.size() - 2, 1))
	idx = clampi(idx, 0, _clips.size() - 1)
	var p := _snd[_snd_i]
	_snd_i = (_snd_i + 1) % _snd.size()
	p.stream = _clips[idx]
	p.pitch_scale = randf_range(0.9, 1.15)
	p.volume_db = linear_to_db(clampf(lerpf(0.45, 1.0, s) * gain, 0.001, 2.0))
	p.play()


func update(delta: float, gas: float, rpm: float, running: bool) -> void:
	_cd = maxf(_cd - delta, 0.0)
	_pop_idle += delta
	if _pop_idle > POP_WINDOW:
		_pops = 0
	_update_heat(delta)
	# queued crackle pops
	var i := 0
	while i < _queue.size():
		var q: Array = _queue[i]
		q[0] = float(q[0]) - delta
		if float(q[0]) <= 0.0:
			pop(float(q[1]))
			_queue.remove_at(i)
		else:
			i += 1
	if not running:
		_gas_prev = gas
		_armed = false
		_queue.clear()
		return
	# gas released: bang + crackle (every press -> release gives sparks, even a very short tap)
	if gas > 0.5:
		_armed = true
	elif _armed:
		_armed = false
		if rpm > LIFT_MIN_RPM and _cd <= 0.0:
			_cd = LIFT_COOLDOWN
			if randf() >= pop_chance:   # 55% of the time: nothing, the car just drives
				_gas_prev = gas
				return
			var s := clampf((rpm - 1200.0) / 5000.0, 0.3, 1.0)
			pop(s)
			var n := 1 + int(s * 4.0)
			var t := 0.0
			for k in n:
				t += randf_range(0.06, 0.17)
				_queue.append([t, s * randf_range(0.3, 0.7)])
	# rev limiter: pops while the pedal is held
	if gas > 0.5 and rpm > LIMITER_RPM:
		_lim_t -= delta
		if _lim_t <= 0.0:
			_lim_t = randf_range(0.08, 0.2)
			if randf() < pop_chance:
				pop(randf_range(0.4, 0.8))
	else:
		_lim_t = 0.0
	_gas_prev = gas


## Section 5: a gear change (EngineSfx.shifted): a bang + a few crackles between every gear and the next.  Connect: _eng.shifted.connect(_exh.on_shift)
func on_shift(up: bool) -> void:
	if _tips.is_empty() or not is_inside_tree():
		return
	_cd = maxf(_cd, LIFT_COOLDOWN)
	if randf() >= pop_chance:
		return
	var s := 0.85 if up else 0.55
	pop(s * randf_range(0.85, 1.0))
	var n := (2 + randi() % 3) if up else (1 + randi() % 2)
	var t := 0.0
	for k in n:
		t += randf_range(0.05, 0.13)
		_queue.append([t, s * randf_range(0.3, 0.7)])
	_cd = maxf(_cd, LIFT_COOLDOWN)


## Section 6: the muffler mesh glows.  meshes = the MeshInstance3D nodes of the exhaust (found by name in Car.gd); each surface gets its own material copy.
func set_glow_meshes(meshes: Array) -> void:
	_glow_mats.clear()
	var copies: Dictionary = {}   # source material -> this car's glowing copy (one per source, not one per surface)
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		for sidx in mi.mesh.get_surface_count():
			var src := mi.get_active_material(sidx)
			if copies.has(src):
				mi.set_surface_override_material(sidx, copies[src])
				continue
			var mat: StandardMaterial3D
			if src is StandardMaterial3D:
				mat = (src as StandardMaterial3D).duplicate() as StandardMaterial3D
			else:
				mat = StandardMaterial3D.new()
				mat.albedo_color = Color(0.25, 0.25, 0.27)
				mat.metallic = 0.9
				mat.roughness = 0.35
			mat.emission_enabled = false
			mat.emission = GLOW_COLOR
			mat.emission_energy_multiplier = 0.0
			mi.set_surface_override_material(sidx, mat)
			_glow_mats.append(mat)
			copies[src] = mat


## for cars whose glb has no separate exhaust mesh: short dark pipe stubs at the tips that glow the same way (rear_z = the rear end, car metres)
var _tubes: Array = []   # the stub pipes made by add_tip_tubes


## the Nissan loses its rear step: the stub pipes under it must not float in the air
func hide_tubes() -> void:
	for t in _tubes:
		if is_instance_valid(t):
			(t as Node3D).visible = false


func show_tubes() -> void:
	for t in _tubes:
		if is_instance_valid(t):
			(t as Node3D).visible = true


func add_tip_tubes(radius: float = 0.045, length: float = 0.16) -> void:
	var meshes: Array = []
	for t in _tips:
		var mi := MeshInstance3D.new()
		var c := CylinderMesh.new()
		c.top_radius = radius
		c.bottom_radius = radius
		c.height = length
		c.radial_segments = 14
		c.rings = 1
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.16, 0.16, 0.18)
		mat.metallic = 0.9
		mat.roughness = 0.3
		c.material = mat
		mi.mesh = c
		mi.rotation = Vector3(deg_to_rad(90.0), 0.0, 0.0)   # the cylinder lies along Z (pointing backwards)
		mi.position = t + Vector3(0.0, 0.0, length * 0.5 - 0.02)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		meshes.append(mi)
	_tubes = meshes
	set_glow_meshes(meshes)


func _update_heat(delta: float) -> void:
	if heat > 0.0:
		heat = maxf(heat - (HEAT_COOL + HEAT_COOL_HOT * heat) * delta, 0.0)
	if _glow_mats.is_empty() or absf(heat - _glow_last) < 0.004:
		return
	_glow_last = heat
	var k := heat * heat * (3.0 - 2.0 * heat)   # smoothstep: slow start, then it lights up
	for m in _glow_mats:
		var mat := m as StandardMaterial3D
		mat.emission_enabled = k > 0.01
		mat.emission_energy_multiplier = GLOW_MAX * k
