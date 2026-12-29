class_name CloudField
extends Node3D
## The clouds: separate, real 3D cumulus volumes (world/cloud_volume.gdshader), all drawn by ONE MultiMesh (one draw call).
## Each instance is one sculpted cloud (4 shapes x random size / turn) standing in the world, so there is true parallax and
## aircraft fly around and into them. The layout repeats every PERIOD metres and follows the camera, so the sky never ends.
## The layout uses a fixed seed: every player sees the same sky. The same clouds cast the soft shadows on the ground (Decals).
## Fed by DayNightCycle.gd (colours, weather, moon): set_look / set_storm / set_moon / set_sun_dir.

const SHADER: Shader = preload("res://world/cloud_volume.gdshader")
const GS = preload("res://ui/GameSettings.gd")

const PERIOD: float = 18000.0      # the layout repeats every this many metres; clouds are drawn up to about half of it
const CELLS: int = 12              # one cloud per cell (jittered grid)
const BASE_Y: float = 850.0        # flat base of the cumulus (all condense at the same height)
const SHAPE_BASE: float = 8.0 / 48.0   # height of the flat base inside a shape (tools/bake_clouds.py)
const WIND: Vector2 = Vector2(5.5, 2.0)   # m/s
const FAR: float = 9500.0          # keep = far_fade in the shader
const REBUILD_EVERY: float = 0.3
const SHADOW_PX: int = 256
const SHADOW_PAD: int = 8
const SHADOW_H: float = 900.0      # decal box height: covers ground, roofs and hills
const SHADOW_Y: float = 250.0

var _clouds: Array[Dictionary] = []
var _mm: MultiMesh
var _mmi: MultiMeshInstance3D
var _mat: ShaderMaterial
var _decals: Array[Decal] = []
var _time: float = 0.0
var _rebuild_t: float = 0.0
var _q_poll: float = 0.0
var _drift: Vector2 = Vector2.ZERO
var _fill: float = 0.68            # share of the clouds that exist now (weather / night)
var _overcast: float = 0.0
var _storm: float = 0.0
var _dense: float = 0.0            # 0..1 level of the thick cloud cover
var _cover: float = 0.40
var _weak: bool = false
var _quality: int = -1
var _shadow_fill: float = -10.0
var _shadow_on: bool = false
var _decals_shown: bool = false
var _shadow_k: float = 0.3
var _shadow_a: float = -1.0
var _sun_dir: Vector3 = Vector3(0.3, 0.8, 0.4).normalized()


func _ready() -> void:
	# moved by script every frame: physics interpolation would make it lag / jump
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_weak = GS.is_weak_gpu()
	CloudBake.ensure()
	if not CloudBake.ready():
		set_process(false)
		return
	_make_layout()
	_build_field()
	_build_shadows()
	_poll_quality()


func _make_layout() -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 20261223
	var cell: float = PERIOD / float(CELLS)
	for j in CELLS:
		for i in CELLS:
			var u: float = rng.randf()
			var kind: int = 3          # ragged broken cloud
			var width: float = rng.randf_range(600.0, 950.0)
			if u < 0.18:               # towering
				kind = 0
				width = rng.randf_range(1450.0, 1950.0)
			elif u < 0.40:             # long bank
				kind = 1
				width = rng.randf_range(1400.0, 2000.0)
			elif u < 0.75:             # round puff
				kind = 2
				width = rng.randf_range(850.0, 1300.0)
			var height: float = width * 0.6 * rng.randf_range(0.85, 1.1)
			_clouds.append({
				"pos": Vector2((float(i) + rng.randf_range(0.1, 0.9)) * cell, (float(j) + rng.randf_range(0.1, 0.9)) * cell),
				"size": Vector3(width, height, width * rng.randf_range(0.85, 1.15)),
				"yaw": rng.randf() * TAU,
				"kind": kind,
				"seed": rng.randf(),
				"rank": rng.randf(),   # appears when _fill passes this
				"lift": rng.randf_range(-30.0, 30.0),
			})


func _build_field() -> void:
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3.ONE
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.render_priority = -10   # behind other transparent things (water spray, glass)
	_mat.set_shader_parameter("shape_tex", CloudBake.shape_tex)
	_mat.set_shader_parameter("detail_tex", CloudBake.detail_tex)
	_mat.set_shader_parameter("box_min", CloudBake.box_min)
	_mat.set_shader_parameter("box_max", CloudBake.box_max)
	_mat.set_shader_parameter("far_fade", FAR)
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_custom_data = true
	_mm.mesh = box
	_mm.instance_count = _clouds.size()
	_mm.visible_instance_count = 0
	_mmi = MultiMeshInstance3D.new()
	_mmi.name = "Cumulus"
	_mmi.multimesh = _mm
	_mmi.material_override = _mat
	_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mmi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_mmi.custom_aabb = AABB(Vector3(-1.0e5, -1.0e4, -1.0e5), Vector3(2.0e5, 2.0e4, 2.0e5))
	add_child(_mmi)


## Which clouds are around the camera now, written far to near (they are see-through: the order matters).
func _rebuild(cam_pos: Vector3) -> void:
	var half: float = PERIOD * 0.5
	var thick: float = smoothstep(0.20, 0.60, _overcast)
	var grow: float = 1.0 + (1.9 + 0.7 * _dense) * thick + 0.20 * _storm   # overcast: the 3D clouds spread until they touch and close the sky
	var list: Array = []
	for idx in _clouds.size():
		var c: Dictionary = _clouds[idx]
		var amount: float = clampf((_fill - float(c["rank"])) / 0.08, 0.0, 1.0)
		if amount <= 0.0:
			continue
		var p: Vector2 = c["pos"]
		var s: Vector3 = c["size"]
		# overcast: in every group of three, two clouds join into one mass and the third stays on its own
		var wide: float = grow
		if idx % 3 == 2:
			wide = 1.0 + (0.35 + 2.0 * _dense) * thick   # higher levels: the loner spreads too and closes the gaps
		elif idx % 3 == 1:
			var mate: Dictionary = _clouds[idx - 1]
			var reach: float = (s.x + (mate["size"] as Vector3).x) * 0.22 * grow
			var joined: Vector2 = (mate["pos"] as Vector2) + (p - (mate["pos"] as Vector2)).normalized() * reach
			p = p.lerp(joined, thick)
		# position relative to the drifting node, wrapped to the copy nearest the camera
		var x: float = wrapf(p.x + _drift.x - cam_pos.x, -half, half) + cam_pos.x - _drift.x
		var z: float = wrapf(p.y + _drift.y - cam_pos.z, -half, half) + cam_pos.z - _drift.y
		var flat: float = Vector2(x + _drift.x - cam_pos.x, z + _drift.y - cam_pos.z).length()
		var fade: float = 1.0 - smoothstep(half * 0.82, half * 0.99, flat)   # no popping where the layout wraps
		if fade <= 0.0:
			continue
		var size: Vector3 = Vector3(s.x * wide, s.y * (1.0 - 0.25 * thick + 0.30 * _storm), s.z * wide)
		var y: float = BASE_Y + float(c["lift"]) - 90.0 * _overcast - 90.0 * _storm + size.y * (0.5 - SHAPE_BASE)
		var origin: Vector3 = Vector3(x, y, z)
		var dist: float = (origin + Vector3(_drift.x, 0.0, _drift.y)).distance_squared_to(cam_pos)
		list.append([dist, origin, size, float(c["yaw"]), float(c["kind"]), amount * fade, float(c["seed"])])
	list.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var buf: PackedFloat32Array = PackedFloat32Array()
	buf.resize(_mm.instance_count * 16)
	var o: int = 0
	for e in list:
		var size: Vector3 = e[2]
		var b: Basis = Basis(Vector3.UP, e[3]) * Basis.from_scale(size)
		var at: Vector3 = e[1]
		var row: Array = [b.x.x, b.y.x, b.z.x, at.x, b.x.y, b.y.y, b.z.y, at.y, b.x.z, b.y.z, b.z.z, at.z, e[4], e[5], e[6], 0.0]
		for v in row:
			buf[o] = v
			o += 1
	_mm.buffer = buf
	_mm.visible_instance_count = list.size()


## "sky_fx" 0..2 (settings > graphics) -> samples per cloud pixel. Weak GPUs stay on the lightest tier and get no ground shadows.
func _poll_quality() -> void:
	var q: int = 0 if _weak else clampi(int(GS.get_value("sky_fx")), 0, 2)
	_shadow_on = q > 0
	if _overcast > 0.4:
		q = 0 if _dense > 0.75 else maxi(q - 1, 0)
	if q != _quality:
		_quality = q
		_mat.set_shader_parameter("quality", q)


func _push_fill() -> void:
	# clear day (cover 0.40) = about 3/4 of the clouds, night = few, overcast / storm = all of them
	var f: float = clampf(maxf(_cover * 1.95, _overcast * 1.15) + _storm * 0.35, 0.0, 1.1)
	if absf(f - _fill) > 0.005:
		_fill = f
		_rebuild_t = 0.0


func set_look(light: Color, dark: Color, sun: Color, glow: Color, horizon: Color, dusk_k: float, night_k: float, overcast: float, cover: float, flash: float) -> void:
	if _mat == null:
		return
	_cover = cover
	_overcast = overcast
	_mat.set_shader_parameter("cloud_light", light)
	_mat.set_shader_parameter("cloud_dark", dark)
	_mat.set_shader_parameter("sun_color", sun)
	_mat.set_shader_parameter("glow_color", glow)
	_mat.set_shader_parameter("horizon_color", horizon)
	_mat.set_shader_parameter("dusk_k", dusk_k)
	_mat.set_shader_parameter("night_k", night_k)
	_mat.set_shader_parameter("overcast", overcast)
	_mat.set_shader_parameter("flash", flash)
	_shadow_k = 0.42 * (1.0 - overcast * 0.9) * (1.0 - night_k)   # overcast: the whole ground is already in shade
	_push_fill()


## Storm build-up 0..1 (WeatherController, through DayNightCycle): more cloud, bigger, lower and darker.
func set_storm(k: float) -> void:
	_storm = clampf(k, 0.0, 1.0)
	if _mat != null:
		_mat.set_shader_parameter("storm", _storm)
		_push_fill()


func set_density(k: float) -> void:
	_dense = clampf(k, 0.0, 1.0)


func set_moon(k: float) -> void:
	if _mat != null:
		_mat.set_shader_parameter("moon_k", k)


func set_strike_pos(at: Vector3) -> void:
	if _mat != null:
		_mat.set_shader_parameter("strike_pos", at)


func set_strike(k: float) -> void:
	if _mat != null:
		_mat.set_shader_parameter("strike_k", k)


## Direction TO the sun (world), for the shadow offset.
func set_sun_dir(d: Vector3) -> void:
	if d.length_squared() > 0.0001:
		_sun_dir = d.normalized()


func _process(delta: float) -> void:
	_time += delta
	_q_poll -= delta
	if _q_poll <= 0.0:
		_q_poll = 1.5
		_poll_quality()
	var cam: Camera3D = get_viewport().get_camera_3d()
	var on: bool = cam != null and cam.global_position.y > -3.0   # nothing to draw under the sea / ground
	_mmi.visible = on
	_update_shadows(cam if on else null)
	if not on:
		return
	var d: Vector2 = Vector2(fposmod(WIND.x * _time, PERIOD), fposmod(WIND.y * _time, PERIOD))
	if d.distance_squared_to(_drift) > 10000.0:   # the drift wrapped: the instances must be rewritten this frame
		_rebuild_t = 0.0
	_drift = d
	_mmi.position = Vector3(d.x, 0.0, d.y)       # smooth wind motion without touching the instances
	_rebuild_t -= delta
	if _rebuild_t <= 0.0:
		_rebuild_t = REBUILD_EVERY
		_rebuild(cam.global_position)


# ---------------------------------------------------------------- ground shadows

func _build_shadows() -> void:
	for i in 4:
		var d: Decal = Decal.new()
		d.name = "CloudShadow%d" % i
		var dw: float = PERIOD * float(SHADOW_PX + 2 * SHADOW_PAD) / float(SHADOW_PX)
		d.size = Vector3(dw, SHADOW_H, dw)
		d.albedo_mix = 1.0
		d.normal_fade = 0.55        # only up-facing surfaces get the shadow (not building walls)
		d.upper_fade = 0.05
		d.lower_fade = 0.05
		d.modulate = Color(1.0, 1.0, 1.0, 0.0)
		d.visible = false
		add_child(d)
		_decals.append(d)


## Top-down picture of the clouds that exist now (one seamless tile), with a border for the cross-fade between tiles.
func _bake_shadow() -> void:
	_shadow_fill = _fill
	var cover: PackedByteArray = PackedByteArray()
	cover.resize(SHADOW_PX * SHADOW_PX)
	var n: int = CloudBake.foot_n
	var px: float = PERIOD / float(SHADOW_PX)
	for c in _clouds:
		if float(c["rank"]) >= _fill:
			continue
		var p: Vector2 = c["pos"]
		var s: Vector3 = c["size"]
		var cs: float = cos(float(c["yaw"]))
		var sn: float = sin(float(c["yaw"]))
		var r: int = int(ceil(maxf(s.x, s.z) * 0.6 / px))
		var base: int = int(c["kind"]) * n * n
		for j in range(int(p.y / px) - r, int(p.y / px) + r + 1):
			for i in range(int(p.x / px) - r, int(p.x / px) + r + 1):
				var dx: float = (float(i) + 0.5) * px - p.x
				var dz: float = (float(j) + 0.5) * px - p.y
				var u: float = (dx * cs - dz * sn) / s.x + 0.5
				var v: float = (dx * sn + dz * cs) / s.z + 0.5
				if u < 0.0 or u >= 1.0 or v < 0.0 or v >= 1.0:
					continue
				var at: int = posmod(j, SHADOW_PX) * SHADOW_PX + posmod(i, SHADOW_PX)
				cover[at] = maxi(cover[at], CloudBake.foot[base + int(v * n) * n + int(u * n)])
	var w: int = SHADOW_PX + 2 * SHADOW_PAD
	var rgba: PackedByteArray = PackedByteArray()
	rgba.resize(w * w * 4)
	for y in w:
		for x in w:
			var k: int = posmod(y - SHADOW_PAD, SHADOW_PX) * SHADOW_PX + posmod(x - SHADOW_PAD, SHADOW_PX)
			var edge: float = clampf(float(mini(mini(x, w - 1 - x), mini(y, w - 1 - y))) / float(2 * SHADOW_PAD), 0.0, 1.0)
			var at: int = (y * w + x) * 4
			rgba[at] = 8
			rgba[at + 1] = 12
			rgba[at + 2] = 24
			rgba[at + 3] = int(float(cover[k]) * edge)
	var img: Image = Image.create_from_data(w, w, false, Image.FORMAT_RGBA8, rgba)
	img.generate_mipmaps()
	var tex: ImageTexture = SafeTex.from_image(img)
	for d in _decals:
		d.texture_albedo = tex


## A cloud over point p shades the ground at  p + wind * t - sun.xz / sun.y * height.
## 2 x 2 copies of the same seamless picture around the camera: the picture only changes when the weather does.
func _update_shadows(cam: Camera3D) -> void:
	if _decals.is_empty():
		return
	var a: float = _shadow_k * smoothstep(0.12, 0.35, _sun_dir.y)
	var on: bool = _shadow_on and cam != null and a > 0.01
	if on and absf(_fill - _shadow_fill) > 0.2:
		_bake_shadow()
	if on != _decals_shown:
		_decals_shown = on
		for d in _decals:
			d.visible = on
	if not on:
		return
	if absf(a - _shadow_a) > 0.01:
		_shadow_a = a
		for d in _decals:
			d.modulate = Color(1.0, 1.0, 1.0, a)
	var shift: Vector2 = Vector2(_sun_dir.x, _sun_dir.z) / maxf(_sun_dir.y, 0.2) * (BASE_Y + 150.0)
	var cp: Vector3 = cam.global_position
	var cu: Vector2 = (Vector2(cp.x, cp.z) - _drift + shift) / PERIOD
	var i0: int = int(floor(cu.x - 0.5))
	var j0: int = int(floor(cu.y - 0.5))
	var k: int = 0
	for dj in 2:
		for di in 2:
			var c: Vector2 = Vector2((float(i0 + di) + 0.5) * PERIOD, (float(j0 + dj) + 0.5) * PERIOD) + _drift - shift
			_decals[k].global_position = Vector3(c.x, SHADOW_Y, c.y)
			k += 1


## How much the flat clouds painted on the sky dome still show: 1 near the ground, 0 above the cloud deck (planes).
func sky_factor() -> float:
	var cam: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	return 1.0 if cam == null else 1.0 - smoothstep(BASE_Y - 150.0, BASE_Y + 450.0, cam.global_position.y)
