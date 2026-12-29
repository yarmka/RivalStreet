extends Node3D
## Everything that leaves the surface: the breaking bow wave, thrown spray and real floating foam.
## Both particle kinds are ring buffers in a MultiMesh: written once at birth, animated by the shader.
## Driven only by the boat's own state, so a synced remote boat gets the same effects.

const SeaWaves = preload("res://world/SeaWaves.gd")
const SPRAY_CAP := 2200
const FOAM_CAP := 1100
const HALF_LEN := 3.85

var foam_mat: ShaderMaterial
var wave_mat: ShaderMaterial
var _spray_mat: ShaderMaterial
var _spray: MultiMesh
var _foam: MultiMesh
var _sheet: MeshInstance3D
var _si := 0
var _fi := 0
var _clock := 0.0
var _rush := 0.0
var _acc: Array[float] = [0.0, 0.0, 0.0, 0.0, 0.0]
var _bow_vy := 0.0
var _bow_depth := 0.0
var _cool := 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	foam_mat = _mat("res://vehicles/boat/splash_foam.gdshader", 2)
	wave_mat = _mat("res://vehicles/boat/splash_wave.gdshader", 3)
	_spray_mat = _mat("res://vehicles/boat/splash_spray.gdshader", 4)
	_spray_mat.set_shader_parameter("drop_tex", _droplets())
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	_spray = _ring(quad, _spray_mat, SPRAY_CAP)
	_foam = _ring(_lump_mesh(), foam_mat, FOAM_CAP)
	_sheet = _instance(_sheet_mesh(), wave_mat)


func _mat(path: String, priority: int) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(path)
	m.render_priority = priority
	return m


func _instance(mesh: Mesh, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	_setup(mi, mat)
	return mi


func _setup(gi: GeometryInstance3D, mat: Material) -> void:
	gi.material_override = mat
	gi.top_level = true
	gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	gi.custom_aabb = AABB(Vector3(-40000, -50, -40000), Vector3(80000, 100, 80000))
	add_child(gi)
	gi.global_transform = Transform3D.IDENTITY


func _ring(mesh: Mesh, mat: Material, cap: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = cap
	for i in cap:
		mm.set_instance_transform(i, Transform3D.IDENTITY)
		mm.set_instance_color(i, Color(0, 0, 0, 0))
		mm.set_instance_custom_data(i, Color(0, 0, 0, 0))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	_setup(mmi, mat)
	return mm


## A low irregular dome: centre, a ring of 6 and a ragged rim of 6.
func _lump_mesh() -> ArrayMesh:
	var v := PackedVector3Array([Vector3(0.0, 0.2, 0.0)])
	var uv := PackedVector2Array([Vector2(0.5, 0.5)])
	var idx := PackedInt32Array()
	for ring in 2:
		for i in 6:
			var a := TAU * (i + ring * 0.5) / 6.0
			var r := 0.24 if ring == 0 else 0.5
			var h: float = [0.17, 0.08, 0.14, 0.1, 0.19, 0.07][i] if ring == 0 else 0.0
			v.append(Vector3(cos(a) * r, h, sin(a) * r))
			uv.append(Vector2(cos(a), sin(a)) * r + Vector2(0.5, 0.5))
	for i in 6:
		var j := (i + 1) % 6
		idx.append_array([0, 1 + i, 1 + j, 1 + i, 7 + i, 1 + j, 1 + j, 7 + i, 7 + j])
	return _array_mesh(v, uv, idx)


## Flat parameter grid, shaped entirely in splash_wave.gdshader.
func _sheet_mesh() -> ArrayMesh:
	const LEN := 36
	const UPS := 10
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	for s in [-1.0, 1.0]:
		var base := v.size()
		for i in LEN + 1:
			for j in UPS + 1:
				var bw := -0.3 + 14.3 * pow(i / float(LEN), 1.3)     # denser near the bow
				v.append(Vector3(bw, j / float(UPS), s))
				uv.append(Vector2(i / float(LEN), j / float(UPS)))
		for i in LEN:
			for j in UPS:
				var a := base + i * (UPS + 1) + j
				var b := a + UPS + 1
				idx.append_array([a, b, b + 1, a, b + 1, a + 1])
	return _array_mesh(v, uv, idx)


func _array_mesh(v: PackedVector3Array, uv: PackedVector2Array, idx: PackedInt32Array) -> ArrayMesh:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m


## A soft sprite made of many tiny droplets (used by the mist).
static func _droplets() -> ImageTexture:
	var img := Image.create_empty(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(1, 1, 1, 0))
	for y in 64:
		for x in 64:
			var g := clampf(1.0 - Vector2(x - 32, y - 32).length() / 32.0, 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, g * g * 0.5))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 220:
		var at := Vector2(32, 32) + Vector2.from_angle(rng.randf() * TAU) * pow(rng.randf(), 0.8) * 29.0
		var p := Vector2i(at)
		var a := rng.randf_range(0.5, 1.0) * (1.0 - at.distance_to(Vector2(32, 32)) / 36.0)
		for off in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN]:
			var q: Vector2i = p + off
			if q.x >= 0 and q.y >= 0 and q.x < 64 and q.y < 64:
				img.set_pixel(q.x, q.y, Color(1, 1, 1, maxf(a, img.get_pixel(q.x, q.y).a)))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func _drop(at: Vector3, vel: Vector3, size: float, life: float) -> void:
	_spray.set_instance_custom_data(_si, Color(at.x, at.y, at.z, _clock))
	_spray.set_instance_color(_si, Color(vel.x, vel.y, vel.z, floorf(size * 100.0) * 100.0 + life))
	_si = (_si + 1) % SPRAY_CAP


func _clump(rest: Vector2, drift: Vector2, size: float, life: float) -> void:
	_foam.set_instance_custom_data(_fi, Color(rest.x, rest.y, _clock, size))
	_foam.set_instance_color(_fi, Color(drift.x, drift.y, life, _rng.randf()))
	_fi = (_fi + 1) % FOAM_CAP


## How many to emit this frame for a rate in particles per second.
func _take(slot: int, rate: float, delta: float) -> int:
	_acc[slot] += rate * delta
	var n := int(_acc[slot])
	_acc[slot] -= n
	return n


func _jit(r: float) -> Vector3:
	return Vector3(_rng.randf_range(-r, r), _rng.randf_range(-r, r), _rng.randf_range(-r, r))


## bow_rest / stern_rest: rest positions of the water under bow and stern (BoatWake).
func update(boat, bow_rest: Vector2, stern_rest: Vector2, sea_y: float, delta: float) -> void:
	_clock += delta
	_cool -= delta
	var xf: Transform3D = boat.global_transform
	var vel: Vector3 = boat.linear_velocity
	var speed := Vector2(vel.x, vel.z).length()
	var wet: float = boat.wet
	var target := clampf((speed - 3.0) / 11.0, 0.0, 1.0) * clampf(wet * 3.0, 0.0, 1.0)
	_rush = move_toward(_rush, target, delta * (3.0 if target > _rush else 1.2))
	var push: float = absf(boat.throttle) * boat.prop_immersion

	var t := SeaWaves.time()
	for m in [wave_mat, foam_mat]:
		m.set_shader_parameter("wave_time", t)
		m.set_shader_parameter("sea_y", sea_y)
	foam_mat.set_shader_parameter("clock", _clock)
	_spray_mat.set_shader_parameter("clock", _clock)
	_spray_mat.set_shader_parameter("sea_y", sea_y)
	wave_mat.set_shader_parameter("bow", bow_rest)
	wave_mat.set_shader_parameter("stern", stern_rest)
	wave_mat.set_shader_parameter("rush", _rush)
	_sheet.visible = _rush > 0.05

	var fwd := Vector3(-xf.basis.z.x, 0.0, -xf.basis.z.z).normalized()
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var mid := xf.origin

	# spray torn off the lip of both bow waves
	for i in 2:
		var s := -1.0 if i == 0 else 1.0
		for n in _take(i, 420.0 * _rush * _rush, delta):
			var bw := _rng.randf_range(0.4, 6.5)
			var root := lerpf(0.2, 1.4, smoothstep(0.0, 3.2, bw))
			var p := mid + fwd * (HALF_LEN - bw) + right * s * (root + _rng.randf_range(0.2, 0.5 + 2.0 * _rush))
			p.y = sea_y + SeaWaves.displacement(p.x, p.z, t).y + _rng.randf_range(0.2, 0.5 + 1.3 * _rush)
			var v := vel * _rng.randf_range(0.35, 0.75) + right * s * _rng.randf_range(1.5, 2.0 + 5.0 * _rush)
			v.y = _rng.randf_range(1.0, 2.0 + 4.5 * _rush)
			var big := _rng.randf() < 0.06
			_drop(p + _jit(0.25), v + _jit(0.9), _rng.randf_range(0.6, 1.1) if big else _rng.randf_range(0.04, 0.13), _rng.randf_range(0.6, 1.4))

	# rooster tail and prop wash
	var stern := mid - fwd * HALF_LEN
	stern.y = sea_y + SeaWaves.displacement(stern.x, stern.z, t).y + 0.15
	for n in _take(2, 500.0 * clampf(push * 0.6 + _rush * 0.6, 0.0, 1.0) if wet > 0.05 else 0.0, delta):
		var v := vel * 0.45 - fwd * _rng.randf_range(1.0, 3.0 + 5.0 * _rush) + right * _rng.randf_range(-1.6, 1.6)
		v.y = _rng.randf_range(1.5, 3.0 + 5.5 * _rush)
		var big := _rng.randf() < 0.09
		_drop(stern + _jit(0.35), v, _rng.randf_range(0.7, 1.4) if big else _rng.randf_range(0.04, 0.15), _rng.randf_range(0.7, 1.6))

	# the bow slamming into an oncoming wave throws a burst over both sides
	var nose := xf * Vector3(0.0, 0.0, -3.4)
	var depth := sea_y + SeaWaves.displacement(nose.x, nose.z, t).y - nose.y
	var rise := (depth - _bow_depth) / maxf(delta, 0.001)
	_bow_depth = depth
	_bow_vy = lerpf(_bow_vy, rise, 0.5)
	if _cool <= 0.0 and _bow_vy > 1.6 and speed > 5.0 and depth > -0.1 and wet > 0.05:
		_cool = 0.7
		var hit := clampf(_bow_vy / 4.0 + speed / 20.0, 0.4, 1.4)
		var base := nose
		base.y = sea_y + SeaWaves.displacement(nose.x, nose.z, t).y + 0.2
		for n in int(240.0 * hit):
			var s := -1.0 if n % 2 == 0 else 1.0
			var v := vel * _rng.randf_range(0.5, 1.0) + right * s * _rng.randf_range(0.5, 6.0 * hit) + fwd * _rng.randf_range(-1.0, 2.0)
			v.y = _rng.randf_range(2.0, 7.0 * hit)
			var big := n % 9 == 0
			_drop(base + right * s * _rng.randf_range(0.2, 1.2) + _jit(0.3), v, _rng.randf_range(0.8, 1.6) if big else _rng.randf_range(0.05, 0.16), _rng.randf_range(0.8, 1.7))

	# floating foam: white heart behind the stern that spreads, and what the bow waves drop
	var moving := clampf((speed - 1.5) / 6.0, 0.0, 1.0)
	var side2 := Vector2(right.x, right.z)
	for n in _take(3, 55.0 * maxf(moving, push * 0.6) if wet > 0.05 else 0.0, delta):
		var off := _rng.randfn(0.0, 0.45)
		var drift := side2 * (off * 0.7 + _rng.randf_range(-0.35, 0.35))
		var rest := stern_rest + side2 * off - Vector2(fwd.x, fwd.z) * _rng.randf_range(0.3, 1.8)
		_clump(rest, drift, _rng.randf_range(0.55, 1.35), _rng.randf_range(5.0, 11.0))
	for n in _take(4, 60.0 * _rush, delta):
		var s := -1.0 if _rng.randf() < 0.5 else 1.0
		var bw := _rng.randf_range(2.0, 9.0)
		var u := lerpf(1.4, 3.6, smoothstep(2.0, 9.0, bw)) + _rng.randf_range(-0.3, 1.0)
		var rest := bow_rest.lerp(stern_rest, bw / 7.7) + side2 * s * u
		_clump(rest, side2 * s * _rng.randf_range(0.25, 1.0), _rng.randf_range(0.35, 1.0), _rng.randf_range(3.0, 7.0))
