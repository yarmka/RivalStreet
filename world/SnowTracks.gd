extends Node
## Tyre tracks in the snow (section 7). Every wheel of a car that drives on snow leaves a strip of compressed snow with a tread pattern,
## raised snow banks on both sides (drawn as soft shadow lines), fading slowly (and faster while it keeps snowing).
##
## Cost: ONE MultiMesh = one draw call, a pool of POOL strips (a ring: the oldest strip is reused), one texture made in code (no asset).
## A strip is placed every SEG metres of travel per wheel (one ray down per new strip). Only cars close to the camera are followed.
## No tracks where the snow mask says no snow (asphalt, grass, chosen places: world/SnowMask.gd).
## Created and fed by world/WeatherController.gd (wc = the controller: snow_cover(), is_snowing()).

const SnowMask = preload("res://world/SnowMask.gd")
const GS = preload("res://ui/GameSettings.gd")

const POOL: int = 320
const POOL_WEAK: int = 180
const SEG: float = 0.42                 # metres of travel between two strips of one wheel
const RANGE: float = 48.0               # cars further than this from the camera leave nothing
const WIDTH: float = 0.26               # tyre print width (m)
const FADE_TIME: float = 110.0          # seconds until a strip is gone (snowfall: twice as fast)
const GROUPS: Array = ["cars", "traffic_cars"]
const RAY_MASK: int = 1

var wc: Node = null
var _mm: MultiMesh
var _mmi: MultiMeshInstance3D
var _mat: StandardMaterial3D
var _pool: int = POOL
var _next: int = 0
var _used: int = 0
var _age: PackedFloat32Array = PackedFloat32Array()
var _last: Dictionary = {}              # wheel key -> Vector3 (last strip end), only while the wheel is on snow
var _cars: Array = []
var _scan_t: float = 0.0
var _fade_t: float = 0.0
var _snow_k: float = 0.0


func _ready() -> void:
	process_priority = 210
	_pool = POOL_WEAK if GS.is_weak_gpu() else POOL
	_age.resize(_pool)
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	var pm := PlaneMesh.new()
	pm.size = Vector2(1.0, 1.0)         # x = across the print, z = along it (the strips stretch it)
	_mm.mesh = pm
	_mm.instance_count = _pool
	_mm.visible_instance_count = 0
	_mm.custom_aabb = AABB(Vector3(-3000.0, -300.0, -3000.0), Vector3(6000.0, 600.0, 6000.0))
	_mat = StandardMaterial3D.new()
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat.albedo_texture = _make_tread_texture()
	_mat.vertex_color_use_as_albedo = true
	_mat.roughness = 1.0
	_mat.render_priority = 9            # after the snow overlay (-10), under the footprints (10)
	_mmi = MultiMeshInstance3D.new()
	_mmi.multimesh = _mm
	_mmi.material_override = _mat
	_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mmi.top_level = true
	_mmi.visible = false
	add_child(_mmi)


## One strip of tyre print, 32 x 64: across = x, along = y. Dark compressed centre with a tread (two chevrons per strip, it tiles along the track),
## a soft shadow at both edges where the snow is pushed up into a bank. Colours are blue-grey: snow in the shade of a groove.
func _make_tread_texture() -> ImageTexture:
	var w: int = 32
	var h: int = 64
	var img := Image.create(w, h, true, Image.FORMAT_RGBA8)
	for y in range(h):
		var v: float = (float(y) + 0.5) / float(h)
		for x in range(w):
			var u: float = (float(x) + 0.5) / float(w)
			var d: float = absf(u - 0.5) * 2.0                        # 0 centre .. 1 edge
			var body: float = 1.0 - smoothstep(0.62, 0.86, d)         # the pressed strip
			var bank: float = exp(-pow((d - 0.93) / 0.07, 2.0))       # shadow line of the pushed-up bank
			var t: float = fposmod(v * 2.0 + d * 0.9, 1.0)            # chevrons pointing along the track
			var groove: float = smoothstep(0.0, 0.10, t) * (1.0 - smoothstep(0.20, 0.34, t)) * body
			var n: float = 0.88 + 0.12 * sin(float(x) * 2.3 + float(y) * 1.7)   # a little grain
			var a: float = clampf(body * 0.42 + groove * 0.45 + bank * 0.30, 0.0, 0.92) * n
			var base := Color(0.60, 0.67, 0.79)
			var dark := Color(0.34, 0.40, 0.52)
			var c: Color = base.lerp(dark, clampf(groove * 1.2 + bank * 0.6, 0.0, 1.0))
			img.set_pixel(x, y, Color(c.r, c.g, c.b, a))
	img.generate_mipmaps()
	return SafeTex.from_image(img)


func _process(delta: float) -> void:
	if wc == null or not is_instance_valid(wc):
		return
	var cover: float = float(wc.call("snow_cover"))
	_snow_k = smoothstep(0.06, 0.30, cover)
	if _used == 0 and cover < 0.2:
		_mmi.visible = false
		return
	_mmi.visible = _used > 0 and _snow_k > 0.01
	_fade_t -= delta
	if _fade_t <= 0.0:
		_fade_tick(0.4 + maxf(-_fade_t, 0.0))
		_fade_t = 0.4
	if cover < 0.2:
		_last.clear()
		return
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		return
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = 0.5
		_cars.clear()
		for g in GROUPS:
			for n in get_tree().get_nodes_in_group(String(g)):
				if n is Node3D and not _cars.has(n):
					_cars.append(n)
	var cp: Vector3 = cam.global_position
	var space: PhysicsDirectSpaceState3D = null
	for n in _cars:
		if not is_instance_valid(n) or not (n as Node).is_inside_tree():
			continue
		var car: Node3D = n as Node3D
		var body: Node3D = car
		var ch: Variant = car.get("chassis")
		if ch is Node3D and is_instance_valid(ch as Node3D):
			body = ch as Node3D
		if body.global_position.distance_squared_to(cp) > RANGE * RANGE:
			continue
		if space == null:
			space = get_viewport().world_3d.direct_space_state
		_wheels(car, body, space, cover)


## Looks at the 4 wheels of one car and lays a strip where one has travelled SEG metres on snow.
func _wheels(car: Node3D, body: Node3D, space: PhysicsDirectSpaceState3D, cover: float) -> void:
	var ht: float = 0.85
	var wb: float = 2.9
	var prof: Variant = car.get("_prof")
	if prof is Dictionary:
		ht = float((prof as Dictionary).get("half_track", ht))
		wb = float((prof as Dictionary).get("wheelbase", wb))
	var bas: Basis = body.global_transform.basis
	var org: Vector3 = body.global_position
	var cid: int = car.get_instance_id() * 4
	for i in 4:
		var sx: float = 1.0 if (i % 2) == 0 else -1.0
		var sz: float = 1.0 if (i / 2) % 2 == 0 else -1.0
		var key: int = cid + i
		var pos: Vector3 = org + bas.x * ht * sx + bas.z * wb * 0.5 * sz
		if _last.has(key):
			var lp: Vector3 = _last[key]
			var dx: float = pos.x - lp.x
			var dz: float = pos.z - lp.z
			if dx * dx + dz * dz < SEG * SEG:
				continue                       # not far enough yet (no ray)
		var q := PhysicsRayQueryParameters3D.create(pos + Vector3(0.0, 0.9, 0.0), pos + Vector3(0.0, -2.4, 0.0), RAY_MASK)
		q.exclude = [body.get_rid()] if body is CollisionObject3D else []
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty():
			_last.erase(key)                   # in the air
			continue
		var hp: Vector3 = hit["position"]
		var nrm: Vector3 = hit["normal"]
		if nrm.y < 0.8 or SnowMask.allowed_at_y(hp.x, hp.y, hp.z) < 0.5:
			_last.erase(key)                   # a wall / asphalt / grass / a place without snow
			continue
		if not _last.has(key):
			_last[key] = hp
			continue
		var lp2: Vector3 = _last[key]
		var seg: Vector3 = hp - lp2
		var len: float = seg.length()
		_last[key] = hp
		if len < 0.05 or len > 3.0:
			continue                           # a jump / a teleport: no strip across the gap
		var dir: Vector3 = seg / len
		var right: Vector3 = dir.cross(nrm).normalized()
		var lift: float = 0.020 + 0.035 * cover
		var xf := Transform3D(Basis(right * WIDTH, nrm, dir * (len * 1.08)), (hp + lp2) * 0.5 + nrm * lift)
		_put(xf)


func _put(xf: Transform3D) -> void:
	var idx: int = _next
	_next = (_next + 1) % _pool
	_used = mini(_used + 1, _pool)
	_mm.visible_instance_count = _used
	_mm.set_instance_transform(idx, xf)
	_mm.set_instance_color(idx, Color(1.0, 1.0, 1.0, _snow_k))
	_age[idx] = 0.0


## Ages every strip (a little at a time, not every frame) and fades it with the age and with the snow cover (melting snow takes the tracks with it).
func _fade_tick(dt: float) -> void:
	var rate: float = 2.0 if (wc != null and bool(wc.call("is_snowing"))) else 1.0
	for i in range(_used):
		_age[i] += dt * rate
		var t: float = _age[i] / FADE_TIME
		var a: float = 0.0 if t >= 1.0 else (1.0 - t * t) * _snow_k
		_mm.set_instance_color(i, Color(1.0, 1.0, 1.0, a))
