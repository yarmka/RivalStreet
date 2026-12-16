extends Node3D
## Tyre effects: black skid marks on the ground + white smoke.
## The smoke is REAL TYRE SMOKE: soft cloudy puffs (billboard particles with a noise-cloud texture) born at each rear tyre's contact patch.
## They stay where they were born (world space), roll upwards, swell to about 4x their size, turn from dense white-grey to thin transparent and drift away.
## It does NOT start at once: it only appears after SMOKE_DELAY seconds of continuous drifting / burnout and then builds up slowly.
## update(delta, contact points, ground normals, per-wheel slip 0..1, grounded flags, drift amount 0..1, car basis)   stop()

const MAX_SEG := 4000         # skid segments kept (the oldest are overwritten)
const MIN_STEP := 0.05        # a new mark segment every 0.12 m (smoother curves, and the front end of the mark stays under the tyre)
const MARK_W := 0.30          # width of one tyre mark (m): a real sports tyre is ~0.25-0.3 m
const LIFT := 0.025           # lift above the ground (no z-fighting)
const MARK_ALPHA := 0.78      # peak darkness of a mark (rubber builds up while the slide lasts)
const MARK_RAMP := 0.08       # seconds a slide takes to build from a faint scuff to a full dark mark
const SMOKE_DELAY := 0.7      # seconds of drifting before the first smoke
const SMOKE_RAMP := 2.2       # seconds until the smoke is at full strength
const SMOKE_LIFE := 2.6       # seconds a puff lives
const SMOKE_PUFFS := 52       # particles per rear tyre
const SMOKE_ALPHA := 0.55     # max opacity of the smoke

# ---- soft ground (grass / sand / gravel / mud / water): tyre tracks, dust, clods, spray
const MAX_DIRT := 900
const DIRT_STEP := 0.30
const DIRT_LIFT := 0.05
const DIRT_FADE_START := 30.0
const DIRT_FADE_TIME := 45.0
## per surface: track = rut colour, torn = colour once the tyre digs (wheelspin / slide), ta = track opacity,
## dust = dust / spray colour, da = dust opacity, chunk = flung clods colour, vel = dust speed factor
const SURF := {
	"grass": {"track": Color(0.12, 0.2, 0.06), "torn": Color(0.2, 0.13, 0.07), "ta": 0.40, "dust": Color(0.52, 0.56, 0.38), "da": 0.10, "chunk": Color(0.17, 0.13, 0.06), "vel": 0.8},
	"sand": {"track": Color(0.55, 0.45, 0.3), "torn": Color(0.48, 0.38, 0.25), "ta": 0.42, "dust": Color(0.86, 0.76, 0.56), "da": 0.55, "chunk": Color(0.78, 0.67, 0.47), "vel": 1.0},
	"wet_sand": {"track": Color(0.3, 0.24, 0.17), "torn": Color(0.25, 0.2, 0.14), "ta": 0.55, "dust": Color(0.6, 0.55, 0.45), "da": 0.16, "chunk": Color(0.3, 0.25, 0.18), "vel": 0.7},
	"gravel": {"track": Color(0.5, 0.47, 0.42), "torn": Color(0.4, 0.37, 0.33), "ta": 0.32, "dust": Color(0.72, 0.68, 0.6), "da": 0.42, "chunk": Color(0.55, 0.52, 0.48), "vel": 1.0},
	"mud": {"track": Color(0.12, 0.08, 0.045), "torn": Color(0.09, 0.06, 0.035), "ta": 0.72, "dust": Color(0.3, 0.22, 0.14), "da": 0.08, "chunk": Color(0.11, 0.075, 0.045), "vel": 0.7},
	"water": {"dust": Color(0.92, 0.96, 1.0), "da": 0.55, "vel": 1.5},
}
var _dm: MultiMesh
var _dnext := 0
var _dcount := 0
var _dborn := PackedFloat32Array()
var _dbase := PackedColorArray()
var _dlast: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _dhas: Array[bool] = [false, false, false, false]
var _dust: Array[CPUParticles3D] = []     # one dust / spray emitter per wheel (built the first time a tyre meets soft ground)
var _chunks: Array[CPUParticles3D] = []   # flung clods / stones / mud: rear wheels
var _soft_built := false
var _vel := Vector3.ZERO                  # world velocity of the car, from the rear contact points
var _prev_c := Vector3.ZERO
var _has_prev_c := false
var _mark_age: Array[float] = [0.0, 0.0, 0.0, 0.0]   # how long each tyre has been drawing a mark (marks start faint, then darken)

const MARK_ON := 0.06         # slip needed to start a mark (low: the mark starts the instant the tyre slides)
const TUCK := 0.0             # (no more offset: the caller passes the point right under the drawn tyre, the mark starts exactly there)
## one continuous ribbon: CUSTOM.xyz bends the start edge onto the previous segment's end edge, CUSTOM.w = start alpha / end alpha
const MARK_SHADER := """shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never;
varying float v_a;
varying float v_u;
varying vec3 v_w;
float h21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}
float vnz(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h21(i), h21(i + vec2(1.0, 0.0)), f.x), mix(h21(i + vec2(0.0, 1.0)), h21(i + vec2(1.0, 1.0)), f.x), f.y);
}
void vertex() {
	v_u = VERTEX.x + 0.5;
	float start = step(VERTEX.z, 0.0);
	v_a = COLOR.a * mix(1.0, INSTANCE_CUSTOM.w, start);
	VERTEX += INSTANCE_CUSTOM.xyz * VERTEX.x * start;
	v_w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	float edge = smoothstep(0.0, 0.3, v_u) * smoothstep(1.0, 0.7, v_u);
	float grain = 0.72 + 0.18 * vnz(v_w.xz * 23.0) + 0.10 * vnz(v_w.xz * 4.0);
	ALBEDO = vec3(0.012);
	ALPHA = clamp(v_a * edge * grain, 0.0, 1.0);
}
"""
var _raw: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _has_raw: Array[bool] = [false, false, false, false]
var _prevp: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _has_prevp: Array[bool] = [false, false, false, false]
var _pside: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _palpha: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _mm: MultiMesh
var _next := 0
var _count := 0
var _last: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _has_last: Array[bool] = [false, false, false, false]
var _puffs: Array[CPUParticles3D] = []   # one emitter per rear tyre
static var _puff_tex: ImageTexture
var _time := 0.0
const FADE_START := 25.0      # RivalStreet S6: a mark stays fully dark this long, then fades away over FADE_TIME seconds
const FADE_TIME := 20.0
const FADE_TICK := 0.5
var _born := PackedFloat32Array()
var _base := PackedFloat32Array()
var _fade_t := 0.0
var _drift_t := 0.0
var _k := 0.0
var mark_level := 0.0   # 0..1: how hard the tyres are drawing black skid marks THIS frame (0 = no mark on the ground). TyreSfx plays the squeal only while this is > 0


func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	_build_marks()
	_build_dirt_marks()
	_build_smoke()


func _build_marks() -> void:
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	_mm.use_custom_data = true
	var plane := PlaneMesh.new()
	plane.size = Vector2(1.0, 1.0)
	_mm.mesh = plane
	_mm.instance_count = MAX_SEG
	_born.resize(MAX_SEG)
	_base.resize(MAX_SEG)
	_mm.visible_instance_count = 0
	var sh := Shader.new()
	sh.code = MARK_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.render_priority = 1
	var mi := MultiMeshInstance3D.new()
	mi.name = "SkidMarks"
	mi.multimesh = _mm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-3000, -100, -3000), Vector3(6000, 200, 6000))
	add_child(mi)


## soft round cloud: radial falloff x fractal noise (made once, shared by every car)
static func _cloud_texture() -> ImageTexture:
	if _puff_tex != null:
		return _puff_tex
	var n := 96
	var nf := FastNoiseLite.new()
	nf.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nf.frequency = 0.045
	nf.fractal_type = FastNoiseLite.FRACTAL_FBM
	nf.fractal_octaves = 4
	nf.seed = 7
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var dx := (float(x) + 0.5) / float(n) * 2.0 - 1.0
			var dy := (float(y) + 0.5) / float(n) * 2.0 - 1.0
			var r := sqrt(dx * dx + dy * dy)
			var fall := 1.0 - smoothstep(0.25, 1.0, r)
			var v := nf.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var a := clampf(fall * (0.35 + v * 1.1) - (1.0 - fall) * 0.1, 0.0, 1.0)
			a = a * a * (3.0 - 2.0 * a)
			var shade := 0.80 + 0.20 * v   # slightly darker in the thick parts: gives the puff some volume
			img.set_pixel(x, y, Color(shade, shade, shade, a))
	_puff_tex = ImageTexture.create_from_image(img)
	return _puff_tex


static var _smoke_tex: ImageTexture


## 2x2 atlas of wispy, uneven puffs (each particle picks one, so the cloud does not repeat)
static func _smoke_texture() -> ImageTexture:
	if _smoke_tex != null:
		return _smoke_tex
	var n := 64
	var nf := FastNoiseLite.new()
	nf.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nf.frequency = 0.05
	nf.fractal_type = FastNoiseLite.FRACTAL_FBM
	nf.fractal_octaves = 4
	var img := Image.create(n * 2, n * 2, false, Image.FORMAT_RGBA8)
	for f in 4:
		nf.seed = 31 + f * 17
		for y in n:
			for x in n:
				var wx := nf.get_noise_2d(float(x) + 91.0, float(y)) * 0.35
				var wy := nf.get_noise_2d(float(x), float(y) + 57.0) * 0.35
				var dx := (float(x) + 0.5) / float(n) * 2.0 - 1.0
				var dy := (float(y) + 0.5) / float(n) * 2.0 - 1.0
				var r := sqrt(pow(dx + wx, 2.0) + pow(dy + wy, 2.0))
				var border := 1.0 - smoothstep(0.7, 1.0, sqrt(dx * dx + dy * dy))
				var v := nf.get_noise_2d(float(x) * 1.7, float(y) * 1.7) * 0.5 + 0.5
				var a := clampf((1.0 - smoothstep(0.1, 0.95, r)) * smoothstep(0.2, 0.75, v) * 1.25, 0.0, 1.0) * border
				var shade := clampf(0.82 + 0.18 * v - 0.08 * dy, 0.0, 1.0)
				img.set_pixel(x + (f % 2) * n, y + (f >> 1) * n, Color(shade, shade, shade, a))
	img.generate_mipmaps()
	_smoke_tex = ImageTexture.create_from_image(img)
	return _smoke_tex


func _build_smoke() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.particles_anim_h_frames = 2
	mat.particles_anim_v_frames = 2
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = _smoke_texture()
	mat.albedo_color = Color(0.86, 0.86, 0.87, 1.0)   # tyre smoke is a bright grey-white
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = mat
	var grow := Curve.new()   # a puff swells while it rises
	grow.add_point(Vector2(0.0, 0.18))
	grow.add_point(Vector2(0.25, 0.6))
	grow.add_point(Vector2(1.0, 1.0))
	var ramp := Gradient.new()   # dense at first, then thin and see-through
	ramp.offsets = PackedFloat32Array([0.0, 0.08, 0.35, 0.7, 1.0])
	ramp.colors = PackedColorArray([Color(1, 1, 1, 0.0), Color(1, 1, 1, 0.9), Color(0.9, 0.9, 0.91, 0.55), Color(0.82, 0.82, 0.84, 0.22), Color(0.78, 0.78, 0.8, 0.0)])
	for j in 2:
		var p := CPUParticles3D.new()
		p.name = "Puffs%d" % j
		p.top_level = true
		p.emitting = false
		p.amount = SMOKE_PUFFS
		p.lifetime = SMOKE_LIFE
		p.local_coords = false
		p.randomness = 1.0
		p.lifetime_randomness = 0.35
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.emission_sphere_radius = 0.22
		p.direction = Vector3(0.0, 1.0, 0.0)
		p.spread = 38.0
		p.initial_velocity_min = 0.5
		p.initial_velocity_max = 1.9
		p.gravity = Vector3(0.15, 0.4, 0.08)   # warm smoke keeps rising a little
		p.damping_min = 0.6
		p.damping_max = 1.4
		p.angle_min = -180.0
		p.angle_max = 180.0
		p.angular_velocity_min = -25.0
		p.angular_velocity_max = 25.0
		p.scale_amount_min = 2.4
		p.scale_amount_max = 3.6
		p.scale_amount_curve = grow
		p.color_ramp = ramp
		p.anim_offset_min = 0.0
		p.anim_offset_max = 1.0
		p.mesh = quad
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.visibility_aabb = AABB(Vector3(-40, -5, -40), Vector3(80, 25, 80))
		add_child(p)
		p.global_transform = Transform3D.IDENTITY
		_puffs.append(p)


func stop() -> void:
	mark_level = 0.0
	for i in 4:
		_has_last[i] = false
		_has_raw[i] = false
	_drift_t = 0.0
	_k = 0.0
	for p in _puffs:
		p.emitting = false
	for i in 4:
		_dhas[i] = false
		_mark_age[i] = 0.0
	_has_prev_c = false
	for p in _dust:
		p.emitting = false
	for p in _chunks:
		p.emitting = false


func _process(delta: float) -> void:
	_time += delta
	if _count == 0 and _dcount == 0:
		return
	_fade_t -= delta
	if _fade_t > 0.0:
		return
	_fade_t = FADE_TICK
	if _count > 0:
		var any := false
		for k in _count:
			var age: float = _time - _born[k]
			if age > FADE_START:
				var a: float = _base[k] * clampf(1.0 - (age - FADE_START) / FADE_TIME, 0.0, 1.0)
				_mm.set_instance_color(k, Color(1, 1, 1, a))
				if a > 0.0:
					any = true
			else:
				any = true
		if not any:
			_count = 0
			_next = 0
			_mm.visible_instance_count = 0
	if _dcount > 0:
		var dany := false
		for k in _dcount:
			var dage: float = _time - _dborn[k]
			if dage > DIRT_FADE_START:
				var c: Color = _dbase[k]
				c.a *= clampf(1.0 - (dage - DIRT_FADE_START) / DIRT_FADE_TIME, 0.0, 1.0)
				_dm.set_instance_color(k, c)
				if c.a > 0.0:
					dany = true
			else:
				dany = true
		if not dany:
			_dcount = 0
			_dnext = 0
			_dm.visible_instance_count = 0


func update(delta: float, cps: Array, nrm: Array, skid: Array, oks: Array, drift: float, _car_basis: Basis, surfs: Array = [], slips: Array = []) -> void:
	if delta > 0.0 and bool(oks[2]) and bool(oks[3]):   # car velocity from the rear contact patches (smoothed)
		var c: Vector3 = ((cps[2] as Vector3) + (cps[3] as Vector3)) * 0.5
		if _has_prev_c and c.distance_to(_prev_c) < 6.0:
			_vel = _vel.lerp((c - _prev_c) / delta, 1.0 - exp(-delta * 10.0))
		_prev_c = c
		_has_prev_c = true
	else:
		_has_prev_c = false
	# the points come from the DRAWN wheels (CarWheels.tyre_ground_point): marks start exactly under each tyre, no trailing offset
	var mcps: Array = cps.duplicate()
	var moved: Array[bool] = [false, false, false, false]
	for i in 4:
		if not bool(oks[i]):
			_has_raw[i] = false
			continue
		var cur: Vector3 = cps[i]
		if _has_raw[i]:
			var step_v: Vector3 = cur - _raw[i]
			var sl := step_v.length()
			if sl > 0.005 and sl < 3.0:
				mcps[i] = cur
				moved[i] = true
		_raw[i] = cur
		_has_raw[i] = true
	var mk := 0.0
	for i in 4:
		if oks[i] and float(skid[i]) > MARK_ON:
			_mark_age[i] += delta
			if moved[i]:
				_mark(i, mcps[i], nrm[i], float(skid[i]))
			mk = maxf(mk, float(skid[i]))
		else:
			_has_last[i] = false
			_mark_age[i] = 0.0
	for i in 4:   # remember where each tyre was this frame (the next slide's first segment starts from it)
		_has_prevp[i] = bool(oks[i])
		if oks[i]:
			_prevp[i] = mcps[i]
	if not surfs.is_empty():
		_soft_update(delta, cps, mcps, moved, nrm, oks, surfs, slips)
	mark_level = mk
	# smoke: counts up while the car really drifts / burns the tyres, drops quickly when it stops
	if drift > 0.35:
		_drift_t += delta
	else:
		_drift_t = maxf(_drift_t - delta * 2.5, 0.0)
	var ramp := smoothstep(SMOKE_DELAY, SMOKE_DELAY + SMOKE_RAMP, _drift_t)
	var target := ramp * clampf(drift / 0.6, 0.0, 1.0)
	_k = lerpf(_k, target, 1.0 - exp(-delta * (1.2 if target > _k else 3.0)))
	for j in 2:
		var w := 2 + j   # rear wheels
		var p: CPUParticles3D = _puffs[j]
		var emit: bool = _k > 0.04 and bool(oks[w]) and float(skid[w]) > 0.1
		if emit:
			var pos: Vector3 = cps[w]
			p.global_position = pos + Vector3.UP * 0.12
			var vd: Vector3 = Vector3(_vel.x, 0.0, _vel.z)
			p.direction = (Vector3.UP + vd * 0.06).normalized()   # the cloud is thrown a little along the slide, then hangs in the air
			p.color = Color(1.0, 1.0, 1.0, clampf(_k, 0.0, 1.0) * SMOKE_ALPHA)
			p.scale_amount_min = lerpf(1.6, 2.4, _k)
			p.scale_amount_max = lerpf(2.4, 3.8, _k)
		p.emitting = emit


func _mark(i: int, cp: Vector3, n: Vector3, inten: float) -> void:
	if not _has_last[i]:
		_palpha[i] = 0.0
		_has_last[i] = true
		if _has_prevp[i] and cp.distance_to(_prevp[i]) < 3.0:
			_last[i] = _prevp[i]   # start from the tyre's position one frame earlier
		else:
			_last[i] = cp
			return
	var d: Vector3 = cp - _last[i]
	var dist := d.length()
	if dist < MIN_STEP:
		return
	if dist > 3.0:   # teleport / jump: start over
		_palpha[i] = 0.0
		_last[i] = cp
		return
	var dir := d / dist
	var side := n.cross(dir).normalized()
	if not cp.is_finite() or not n.is_finite() or not dir.is_finite() or side.length_squared() < 0.5:
		_last[i] = cp   # (a NaN / degenerate mark became a giant white / pink sheet)
		return
	var b := Basis(side * MARK_W, n, dir * dist)
	var mid := (cp + _last[i]) * 0.5 + n * LIFT
	_mm.set_instance_transform(_next, Transform3D(b, mid))
	var ramp: float = smoothstep(0.0, MARK_RAMP, _mark_age[i])   # a slide starts as a faint scuff and darkens
	var a0: float = clampf(inten * 1.3, 0.25, 1.0) * MARK_ALPHA * lerpf(0.85, 1.0, ramp) * randf_range(0.9, 1.0)
	# join to the previous segment (not after a gap or a direction flip)
	var joined: bool = _palpha[i] > 0.0 and _pside[i].dot(side) > 0.5
	var bend := Vector3.ZERO
	var start_a := 0.0   # a new mark fades in
	if joined:
		bend = b.inverse() * ((_pside[i] - side) * MARK_W)
		start_a = _palpha[i] / a0
	_mm.set_instance_custom_data(_next, Color(bend.x, bend.y, bend.z, start_a))
	_pside[i] = side
	_palpha[i] = a0
	_born[_next] = _time
	_base[_next] = a0
	_mm.set_instance_color(_next, Color(1, 1, 1, a0))
	_next = (_next + 1) % MAX_SEG
	_count = mini(_count + 1, MAX_SEG)
	_mm.visible_instance_count = _count
	_last[i] = cp


# ───────────────────────── textures ─────────────────────────

static var _dirt_tex: ImageTexture


## tread print for soft ground: soft borders + a faint chevron pattern that repeats along the track
static func _dirt_texture() -> ImageTexture:
	if _dirt_tex != null:
		return _dirt_tex
	var n := 32
	var nf := FastNoiseLite.new()
	nf.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nf.frequency = 0.25
	nf.seed = 23
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var u := (float(x) + 0.5) / float(n)
			var v := (float(y) + 0.5) / float(n)
			var prof := smoothstep(0.0, 0.25, u) * smoothstep(1.0, 0.75, u)
			var s_ := fposmod(v * 3.0 + absf(u - 0.5) * 2.2, 1.0)
			var tread := 0.7 + 0.3 * smoothstep(0.42, 0.58, s_)
			var noise := 0.8 + 0.2 * (nf.get_noise_2d(float(x), float(y)) * 0.5 + 0.5)
			img.set_pixel(x, y, Color(1, 1, 1, clampf(prof * tread * noise, 0.0, 1.0)))
	_dirt_tex = ImageTexture.create_from_image(img)
	return _dirt_tex


# ───────────────────────── soft ground: tracks ─────────────────────────

func _build_dirt_marks() -> void:
	_dm = MultiMesh.new()
	_dm.transform_format = MultiMesh.TRANSFORM_3D
	_dm.use_colors = true
	var plane := PlaneMesh.new()
	plane.size = Vector2(1.0, 1.0)
	_dm.mesh = plane
	_dm.instance_count = MAX_DIRT
	_dborn.resize(MAX_DIRT)
	_dbase.resize(MAX_DIRT)
	_dm.visible_instance_count = 0
	var mat := StandardMaterial3D.new()   # lit (not unshaded): pale sand ruts must not glow at night
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = _dirt_texture()
	mat.roughness = 1.0
	mat.metallic_specular = 0.0
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.render_priority = 1
	var mi := MultiMeshInstance3D.new()
	mi.name = "DirtTracks"
	mi.multimesh = _dm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-3000, -200, -3000), Vector3(6000, 400, 6000))
	add_child(mi)


func _dirt_mark(i: int, cp: Vector3, n: Vector3, prof: Dictionary, slip: float, speed: float) -> void:
	if not _dhas[i]:
		_dlast[i] = cp
		_dhas[i] = true
		return
	var d: Vector3 = cp - _dlast[i]
	var dist := d.length()
	if dist < DIRT_STEP:
		return
	if dist > 3.0:
		_dlast[i] = cp
		return
	var dir := d / dist
	var side := n.cross(dir).normalized()
	if not cp.is_finite() or not n.is_finite() or not dir.is_finite() or side.length_squared() < 0.5:
		_dlast[i] = cp
		return
	var dig := clampf(slip * 1.6, 0.0, 1.0)   # sliding / wheelspin: the tyre digs deeper and throws the top layer away
	var width := MARK_W * lerpf(0.95, 1.5, dig)
	var b := Basis(side * width, n, dir * (dist * 1.12))
	var mid := (cp + _dlast[i]) * 0.5 + n * DIRT_LIFT
	_dm.set_instance_transform(_dnext, Transform3D(b, mid))
	var col: Color = (prof["track"] as Color).lerp(prof["torn"] as Color, dig)
	col.a = float(prof["ta"]) * lerpf(0.65, 1.0, clampf(speed / 12.0 + dig, 0.0, 1.0)) * lerpf(1.0, 1.35, dig)
	col.a = clampf(col.a * randf_range(0.88, 1.0), 0.0, 0.9)
	_dborn[_dnext] = _time
	_dbase[_dnext] = col
	_dm.set_instance_color(_dnext, col)
	_dnext = (_dnext + 1) % MAX_DIRT
	_dcount = mini(_dcount + 1, MAX_DIRT)
	_dm.visible_instance_count = _dcount
	_dlast[i] = cp


# ───────────────────────── soft ground: dust, clods, spray ─────────────────────────

func _build_soft() -> void:
	_soft_built = true
	var dmat := StandardMaterial3D.new()
	dmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dmat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	dmat.billboard_keep_scale = true
	dmat.particles_anim_h_frames = 1
	dmat.particles_anim_v_frames = 1
	dmat.vertex_color_use_as_albedo = true
	dmat.albedo_texture = _cloud_texture()
	dmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	dmat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = dmat
	var grow := Curve.new()
	grow.add_point(Vector2(0.0, 0.3))
	grow.add_point(Vector2(0.4, 0.8))
	grow.add_point(Vector2(1.0, 1.0))
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.15, 1.0])
	ramp.colors = PackedColorArray([Color(1, 1, 1, 0.0), Color(1, 1, 1, 1.0), Color(1, 1, 1, 0.0)])
	for j in 4:
		var p := CPUParticles3D.new()
		p.name = "Dust%d" % j
		p.top_level = true
		p.emitting = false
		p.amount = 24
		p.lifetime = 1.5
		p.local_coords = false
		p.randomness = 1.0
		p.lifetime_randomness = 0.4
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.emission_sphere_radius = 0.2
		p.direction = Vector3.UP
		p.spread = 55.0
		p.initial_velocity_min = 0.6
		p.initial_velocity_max = 2.2
		p.gravity = Vector3(0.0, 0.1, 0.0)
		p.damping_min = 0.8
		p.damping_max = 1.6
		p.angle_min = -180.0
		p.angle_max = 180.0
		p.scale_amount_min = 0.9
		p.scale_amount_max = 1.7
		p.scale_amount_curve = grow
		p.color_ramp = ramp
		p.mesh = quad
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.visibility_aabb = AABB(Vector3(-40, -5, -40), Vector3(80, 25, 80))
		add_child(p)
		p.global_transform = Transform3D.IDENTITY
		_dust.append(p)
	var cmat := StandardMaterial3D.new()
	cmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cmat.vertex_color_use_as_albedo = true
	var sph := SphereMesh.new()
	sph.radius = 0.05
	sph.height = 0.09
	sph.radial_segments = 5
	sph.rings = 3
	sph.material = cmat
	for j in 2:
		var c := CPUParticles3D.new()
		c.name = "Clods%d" % j
		c.top_level = true
		c.emitting = false
		c.amount = 26
		c.lifetime = 0.9
		c.local_coords = false
		c.randomness = 1.0
		c.lifetime_randomness = 0.3
		c.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		c.emission_sphere_radius = 0.15
		c.direction = Vector3.UP
		c.spread = 30.0
		c.initial_velocity_min = 2.5
		c.initial_velocity_max = 7.0
		c.gravity = Vector3(0.0, -9.8, 0.0)
		c.scale_amount_min = 0.6
		c.scale_amount_max = 1.6
		c.mesh = sph
		c.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		c.visibility_aabb = AABB(Vector3(-40, -5, -40), Vector3(80, 25, 80))
		add_child(c)
		c.global_transform = Transform3D.IDENTITY
		_chunks.append(c)


func _soft_update(_delta: float, cps: Array, mcps: Array, moved: Array[bool], nrm: Array, oks: Array, surfs: Array, slips: Array) -> void:
	var speed := Vector2(_vel.x, _vel.z).length()
	var vdir := Vector3(_vel.x, 0.0, _vel.z) / maxf(speed, 0.001)
	var any_soft := false
	for i in 4:
		var key: String = String(surfs[i]) if i < surfs.size() else ""
		var prof: Variant = SURF.get(key)
		if prof == null or not bool(oks[i]):
			_dhas[i] = false
			if _soft_built:
				_dust[i].emitting = false
				if i >= 2:
					_chunks[i - 2].emitting = false
			continue
		any_soft = true
		if not _soft_built:
			_build_soft()
		var pr: Dictionary = prof
		var slip := float(slips[i]) if i < slips.size() else 0.0
		if pr.has("track") and speed > 1.2:
			if moved[i]:
				_dirt_mark(i, mcps[i], nrm[i], pr, slip, speed)
		else:
			_dhas[i] = false
		# dust / spray: grows with speed, much stronger while the tyre slides or spins
		var k := clampf(speed / 20.0, 0.0, 1.0) * 0.55 + slip * 0.9
		var d: CPUParticles3D = _dust[i]
		var emit: bool = k > 0.1 and speed > 1.5
		if emit:
			var kk := clampf(k, 0.0, 1.0)
			var vf := float(pr["vel"])
			d.global_position = (cps[i] as Vector3) + Vector3.UP * 0.1
			d.direction = (Vector3.UP * 0.8 - vdir * 0.35).normalized()
			d.initial_velocity_max = (1.4 + 2.2 * kk) * vf
			d.scale_amount_min = lerpf(0.7, 1.3, kk)
			d.scale_amount_max = lerpf(1.2, 2.4, kk)
			var dc: Color = pr["dust"]
			dc.a = float(pr["da"]) * kk
			d.color = dc
		d.emitting = emit
		if i >= 2:
			var c: CPUParticles3D = _chunks[i - 2]
			var ce: bool = pr.has("chunk") and slip > 0.25 and speed > 1.0
			if ce:
				c.global_position = (cps[i] as Vector3) + Vector3.UP * 0.08
				c.direction = (Vector3.UP * 1.0 - vdir * 0.9).normalized()   # thrown up and back by the spinning tyre
				c.initial_velocity_max = 3.0 + 5.0 * clampf(slip, 0.0, 1.0)
				c.color = pr["chunk"]
			c.emitting = ce
	if not any_soft and _soft_built:
		for p in _dust:
			p.emitting = false
		for p in _chunks:
			p.emitting = false
