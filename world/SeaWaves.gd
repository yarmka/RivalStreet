extends RefCounted
## One definition of the waves for BOTH the shaders (world/ocean.gdshaderinc) and the physics: a baked looping FFT ocean
## (tools/bake_ocean.py). The CPU reads the very same bytes the GPU draws, so everything floats on the visible waves.
## Two layers of the same data: 96 m (16 s loop) and 245.76 m (25.6 s loop, longer swell); they never line up = no visible tiling.
## Shared clock (system time, wrapped by PERIOD), so every player sees the same wave.

const N: int = 128
const FRAMES: int = 64
const RANGE_H: float = 4.0
const L1: float = 96.0
const T1: float = 16.0
const L2: float = 245.76
const T2: float = 25.6
const K2: float = 0.6                    # height of the long layer relative to the short one
const L3: float = 31.35                  # short wind waves on top
const T3: float = 9.142857
const K3: float = 0.30
const ANG3: float = 0.22
const ANG1: float = 0.70                 # wave travel direction (rad in x/z), fixed: turning a world-sized tile would make it race
const ANG2: float = 1.22
const PERIOD: float = 1024.0
const MAX_AMP: float = 0.62              # m, standard deviation of the height in a storm (waves about 2 m high)
const MIN_AMP: float = 0.12
const DISP_PATH := "res://assets/sea/ocean_disp.bin"

const SEA_Y: float = -1.5                # old sea profile / sea_water.gdshader terrain_h()
const BEACH_W: float = 28.0
const FLOOR_Y: float = -16.0
const WIND_BASE_DEG: float = 40.0

static var swell: float = 0.45           # 0..1
static var wind_dir: Vector2 = Vector2(0.765, 0.644)
static var clock_offset: float = 0.0     # s, host's system clock minus mine (set by LanNet in a room)
static var _data: PackedByteArray = PackedByteArray()
static var wake_sample: Callable = Callable()   # (x, z) -> m: the waves of the boat, simulated in C++ (vehicles/boat/BoatWake.gd)
static var wake_off: bool = false        # the boat itself must not sink into its own wake


static func wake_height(x: float, z: float) -> float:
	if wake_off or not wake_sample.is_valid():
		return 0.0
	return float(wake_sample.call(x, z))


static func data() -> PackedByteArray:
	if _data.is_empty():
		_data = FileAccess.get_file_as_bytes(DISP_PATH)
		if _data.size() != N * N * FRAMES * 4:
			push_error("SeaWaves: missing " + DISP_PATH + " (run tools/bake_ocean.py; add *.bin to the export filter)")
			_data = PackedByteArray()
			_data.resize(N * N * FRAMES * 4)
			_data.fill(128)
	return _data


static func now() -> float:
	return Time.get_unix_time_from_system() + clock_offset


static func time() -> float:
	return fposmod(now(), PERIOD)


static func amplitude() -> float:
	return lerpf(MIN_AMP, MAX_AMP, pow(clampf(swell, 0.0, 1.0), 1.3))


static func group_depth() -> float:
	return 0.0


static func envelope(_x: float, _z: float, _t: float) -> float:
	return 1.0


## (height, shift along the layer x, shift along the layer z) in units, trilinear (x, z, time).
static func _sample(u: float, v: float, ft: float) -> Vector3:
	var d := data()
	var fx := fposmod(u, 1.0) * N
	var fz := fposmod(v, 1.0) * N
	var ff := fposmod(ft, 1.0) * FRAMES
	var x0 := int(fx) % N
	var z0 := int(fz) % N
	var f0 := int(ff) % FRAMES
	var tx := fx - floorf(fx)
	var tz := fz - floorf(fz)
	var tf := ff - floorf(ff)
	var x1 := (x0 + 1) % N
	var z1 := (z0 + 1) % N
	var out := Vector3.ZERO
	for i in 2:
		var base := ((f0 + i) % FRAMES) * N * N
		var w := tf if i == 1 else 1.0 - tf
		var a := (base + z0 * N + x0) * 4
		var b := (base + z0 * N + x1) * 4
		var c := (base + z1 * N + x0) * 4
		var e := (base + z1 * N + x1) * 4
		var wa := (1.0 - tx) * (1.0 - tz) * w
		var wb := tx * (1.0 - tz) * w
		var wc := (1.0 - tx) * tz * w
		var we := tx * tz * w
		out.x += d[a] * wa + d[b] * wb + d[c] * wc + d[e] * we
		out.y += d[a + 1] * wa + d[b + 1] * wb + d[c + 1] * wc + d[e + 1] * we
		out.z += d[a + 2] * wa + d[b + 2] * wb + d[c + 2] * wc + d[e + 2] * we
	return (out / 255.0 * 2.0 - Vector3.ONE) * RANGE_H


## Surface point that starts at rest position (x, z): (world shift x, height, world shift z).
static func displacement(x: float, z: float, t: float) -> Vector3:
	var amp := amplitude()
	var out := Vector3.ZERO
	for layer in 3:
		var ang: float = [ANG1, ANG2, ANG3][layer]
		var ll: float = [L1, L2, L3][layer]
		var tt: float = [T1, T2, T3][layer]
		var c := cos(ang)
		var s := sin(ang)
		var v := _sample((x * c + z * s) / ll, (-x * s + z * c) / ll, t / tt)
		var k: float = amp * [1.0, K2, K3][layer]
		out += Vector3(v.y * c - v.z * s, v.x, v.y * s + v.z * c) * k
	return out


static func height(x: float, z: float) -> float:
	return height_at(x, z, time())


## Height of the surface above the point (x, z): the choppy shift is undone first.
static func height_at(x: float, z: float, t: float) -> float:
	var qx := x
	var qz := z
	var d := displacement(qx, qz, t)
	for i in 2:
		qx = x - d.x
		qz = z - d.z
		d = displacement(qx, qz, t)
	return d.y + wake_height(x, z)


static func terrain_h(d: float) -> float:
	if d <= 0.0:
		return 0.0
	if d < BEACH_W:
		var t: float = d / BEACH_W
		return SEA_Y * (0.55 * t + 0.45 * t * t)
	var k: float = d - BEACH_W
	var h: float = SEA_Y - 0.0667 * k
	if k > 60.0:
		h = SEA_Y - 4.0 - (k - 60.0) * 0.12
	return maxf(h, FLOOR_Y)


static func shoal(x: float, z: float) -> float:
	var d: float = WaterQuery.slab_distance(Vector3(x, 0.0, z))
	if d < 0.0:
		return 1.0
	return lerpf(0.5, 1.0, smoothstep(0.3, 4.0, WaterQuery.sea_y - terrain_h(d)))


static func surface_height(x: float, z: float) -> float:
	return height(x, z) * shoal(x, z)


static func update_wind() -> void:
	var ang: float = deg_to_rad(WIND_BASE_DEG)
	wind_dir = Vector2(cos(ang), sin(ang))


static func slope(x: float, z: float) -> Vector2:
	var e: float = 0.6
	var t: float = time()
	var h0: float = height_at(x, z, t)
	return Vector2((height_at(x + e, z, t) - h0) / e, (height_at(x, z + e, t) - h0) / e)


static func vertical_speed(x: float, z: float) -> float:
	var t: float = time()
	return (height_at(x, z, t) - height_at(x, z, t - 0.05)) / 0.05

const WaterQuery = preload("res://world/WaterQuery.gd")
