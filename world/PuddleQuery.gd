class_name PuddleQuery
extends RefCounted
## Where are the rain puddles? The SAME formula as the puddle mask in world/surface_weather.gdshader (organic noise blobs on flat ground), so the CPU
## (splashes under feet / wheels, see world/WaterEffects.gd) agrees with what the shader draws on the ground. Pure maths: no nodes, no textures.
## wet = WeatherController.wetness() (0..1). Returns 0..1: 1 = inside a puddle, 0 = dry / damp ground.

const ROT_X := Vector2(0.80, 0.60)    # the shader's ROT matrix columns
const ROT_Y := Vector2(-0.60, 0.80)


static func _fract(v: float) -> float:
	return v - floorf(v)


static func _hash21(p: Vector2) -> float:
	var a: float = _fract(p.x * 0.1031)
	var b: float = _fract(p.y * 0.1031)
	var c: float = a                                  # fract(vec3(p.xyx) * 0.1031)
	var d: float = a * (b + 33.33) + b * (c + 33.33) + c * (a + 33.33)   # dot(p3, p3.yzx + 33.33)
	a += d
	b += d
	c += d
	return _fract((a + b) * c)


static func _noise2(p: Vector2) -> float:
	var i := Vector2(floorf(p.x), floorf(p.y))
	var f := Vector2(p.x - i.x, p.y - i.y)
	f = f * f * (Vector2(3.0, 3.0) - 2.0 * f)
	var a: float = _hash21(i)
	var b: float = _hash21(i + Vector2(1.0, 0.0))
	var c: float = _hash21(i + Vector2(0.0, 1.0))
	var d: float = _hash21(i + Vector2(1.0, 1.0))
	return lerpf(lerpf(a, b, f.x), lerpf(c, d, f.x), f.y)


static func _fbm3(p: Vector2) -> float:
	var v: float = 0.0
	var a: float = 0.5
	for i in 3:
		v += a * _noise2(p)
		p = (ROT_X * p.x + ROT_Y * p.y) * 2.03 + Vector2(17.0, 3.0)
		a *= 0.5
	return v / 0.875


const _Map = preload("res://world/PuddleMap.gd")


## 0..1 puddle amount at world x / z for the wetness `wet` (the shader's `puddle` value, before the flat-ground mask).
## `y` (optional): the height of the thing that touches the water. Where the basin map knows the ground, a surface far above it (a roof) has no puddle.
static func amount(x: float, z: float, wet: float, y: float = NAN) -> float:
	if wet <= 0.01:
		return 0.0
	var q := Vector2(x, z) * 0.30
	q += 0.9 * Vector2(_noise2(q * 1.3 + Vector2(3.1, 3.1)), _noise2(q * 1.3 + Vector2(8.7, 8.7)))
	var nn: float = _fbm3(q)
	var pw: float = sqrt(clampf(wet, 0.0, 1.0))
	var basin: float = _Map.basin_at(x, z)
	if basin < 0.0:   # no basin map here: plain noise blobs (the same formula as the shader without a map)
		return smoothstep(0.60 - 0.28 * pw, 0.64 - 0.28 * pw, nn)
	if not is_nan(y):
		var gy: float = _Map.ground_at(x, z)
		if not is_nan(gy) and absf(y - gy) > _Map.GROUND_TOL:
			return 0.0
	var v: float = nn * 0.55 + basin * 0.65
	var thr: float = lerpf(0.72, 0.22, pw)
	return smoothstep(thr, thr + 0.04, v)
